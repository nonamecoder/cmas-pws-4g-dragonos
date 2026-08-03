#!/usr/bin/env python3
"""
Null-uplink responder for srsRAN 4G ZMQ cells (cmas-pws-4g-dragonos).

OPTIONAL FALLBACK TOOL — normally not needed.

The shipped TX-only profile (`config/enb_hackrf.conf`) deliberately sets **no
`rx_port`**, so the eNB's zmq receiver is disabled and returns zeros
immediately; the downlink flows continuously on its own.

If you ever run a config that re-adds `rx_port` (e.g. an old `enb_hackrf.conf`
with `rx_port=tcp://127.0.0.1:2001`), the eNB's ZMQ driver asks a peer for
uplink samples every baseband frame, and with no peer answering the PHY
stalls after ~3 frames — the downlink (our CMAS broadcast) stops and the
bridge shows reply timeouts. This tiny REP server answers every uplink
request with an all-zeros frame (silence: no UE is present), which keeps the
eNB producing downlink at full rate::

    srsENB rx_port (ZMQ REQ client, tcp://127.0.0.1:2001)
        -> this responder (ZMQ REP)
        -> complex64 zero frame   (one 10 ms LTE frame = 115200 samples
                                   @ the 11.52 Msps base_srate)

Usage::

    python3 zmq_null_rx.py &          # then start the bridge / hackrf_tx.sh

FOR AUTHORIZED RESEARCH ONLY.
"""

import argparse
import signal
import sys
import time

DEFAULT_RX_PORT = "tcp://127.0.0.1:2001"
# One 10 ms LTE frame of complex64 (8 bytes/sample) at 11.52 Msps - the
# base_srate of the shipped config/enb_hackrf.conf profile. The zmq wire
# rate is base_srate, NOT n_prb's nominal rate (the eNB resamples
# internally), so n_prb = 6 here does NOT mean 1.92 Msps:
#   115200 samples * 8 bytes = 921600 bytes.
# For another base_srate pass --frame-bytes = int(srate * 0.01) * 8
# (e.g. 23.04 Msps -> 1843200 bytes).
DEFAULT_FRAME_BYTES = 921600

running = True


def _stop(_sig, _frame):
    global running
    running = False


def log(msg: str) -> None:
    sys.stderr.write(msg if msg.endswith("\n") else msg + "\n")
    sys.stderr.flush()


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Null-uplink (all-zeros) responder for an srsENB ZMQ rx_port "
                    "(fallback for configs that set rx_port).")
    parser.add_argument("-p", "--port", default=DEFAULT_RX_PORT,
                        help="ZMQ REP address to bind, must equal the eNB "
                             "rx_port (default %(default)s)")
    parser.add_argument("--frame-bytes", type=int, default=DEFAULT_FRAME_BYTES,
                        help="bytes per zero frame = complex64 samples * 8 "
                             "(default %(default)s = one 10 ms frame @ "
                             "11.52 Msps base_srate)")
    parser.add_argument("--status-interval", type=float, default=30.0,
                        help="seconds between status lines, 0 = quiet "
                             "(default %(default)s)")
    args = parser.parse_args()

    import zmq  # pyzmq, same dependency as the bridge

    signal.signal(signal.SIGINT, _stop)
    signal.signal(signal.SIGTERM, _stop)

    ctx = zmq.Context()
    sock = ctx.socket(zmq.REP)
    sock.setsockopt(zmq.LINGER, 0)
    sock.bind(args.port)

    zeros = b"\x00" * args.frame_bytes
    log(f"[null-rx] REP bound on {args.port}, answering with {args.frame_bytes}-byte zero frames")

    frames = 0
    last_status = time.time()
    while running:
        try:
            if sock.poll(500):
                sock.recv()
                sock.send(zeros)
                frames += 1
                now = time.time()
                if args.status_interval > 0 and now - last_status >= args.status_interval:
                    log(f"[null-rx] {frames} uplink frames served")
                    last_status = now
        except zmq.error.ZMQError as exc:
            log(f"[null-rx] ZMQ error: {exc}")
            time.sleep(0.2)

    log(f"[null-rx] stopped. total {frames} uplink frames served")
    sock.close()
    ctx.term()
    return 0


if __name__ == "__main__":
    sys.exit(main())
