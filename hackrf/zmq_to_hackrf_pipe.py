#!/usr/bin/env python3
"""
ZMQ-to-HackRF pipe bridge for srsRAN 4G (srsENB)

Receives baseband I/Q samples from srsENB over ZeroMQ and writes them as
interleaved signed-8-bit (int8) I/Q to stdout, ready to be piped straight into
``hackrf_transfer -t -``.

This is the primary, dependency-light HackRF path for the
cmas-pws-4g-dragonos add-on.  It only needs ``pyzmq`` + ``numpy`` plus the
system ``hackrf_transfer`` binary - the optional ``python_hackrf`` library is
NOT required.

Data path::

    srsENB (ZMQ REP on tx_port)
        -> this bridge (ZMQ REQ client)            # request / reply handshake
        -> complex64 -> int8 interleaved I/Q
        -> stdout
        -> hackrf_transfer -t - -s <srate> ...     # over the air

Protocol notes
--------------
The srsRAN ZMQ RF driver exposes its transmit port as a ZMQ *REP* server: the
receiver sends a (any) request and the eNB replies with one buffer of
``complex<float>`` (numpy ``complex64``) baseband samples at ``base_srate``.
This bridge therefore acts as the *REQ* client.  ``base_srate`` configured in
the eNB ``[rf] device_args`` MUST equal the ``-s`` sample rate handed to
``hackrf_transfer`` (default 11.52 MHz on this box).

Typical use (see hackrf_tx.sh which wires this up automatically)::

    python3 zmq_to_hackrf_pipe.py --port tcp://127.0.0.1:2000 --sample-rate 11.52e6 \\
        | hackrf_transfer -t - -f 1935000000 -s 11520000 -x 47 -a 1

DragonOS defaults: PLMN 001-01, CMAS message id 0x1112,
tx_port tcp://127.0.0.1:2000, base_srate 11.52e6.

FOR AUTHORIZED RESEARCH ONLY - transmit only inside a Faraday cage.
"""

import argparse
import signal
import sys
import time

import numpy as np
import zmq

# ---- DragonOS defaults -----------------------------------------------------
DEFAULT_TX_PORT = "tcp://127.0.0.1:2000"   # srsENB [rf] device_args tx_port
DEFAULT_SAMPLE_RATE = 11.52e6              # must match base_srate / hackrf -s
DEFAULT_PEAK = 100                         # target int8 peak (headroom < 127)
RECV_TIMEOUT_MS = 5000

running = True
frames_received = 0
samples_converted = 0


def _stop(_sig, _frame):
    global running
    running = False


def log(msg: str) -> None:
    """Status/diagnostic output goes to stderr so stdout stays pure I/Q."""
    sys.stderr.write(msg if msg.endswith("\n") else msg + "\n")
    sys.stderr.flush()


def float_to_int8(samples: np.ndarray, peak: int, fixed_scale: float) -> bytes:
    """Convert complex64 samples to interleaved int8 bytes for HackRF.

    Two modes:
      * ``fixed_scale > 0``  -> multiply by a constant factor then clip
                               (preserves OFDM envelope between buffers).
      * ``fixed_scale <= 0`` -> per-buffer peak normalisation to ``peak``
                               (the proven default, guarantees no hard clip).
    """
    if fixed_scale > 0.0:
        scale = fixed_scale
    else:
        max_val = float(np.max(np.abs(samples))) if samples.size else 0.0
        scale = (peak / max_val) if max_val > 0.0 else 0.0

    real = np.clip(samples.real * scale, -127, 127).astype(np.int8)
    imag = np.clip(samples.imag * scale, -127, 127).astype(np.int8)

    interleaved = np.empty(samples.size * 2, dtype=np.int8)
    interleaved[0::2] = real
    interleaved[1::2] = imag
    return interleaved.tobytes()


def make_req_socket(ctx: zmq.Context, port: str) -> zmq.Socket:
    """Create a fresh REQ socket connected to the eNB tx_port."""
    sock = ctx.socket(zmq.REQ)
    sock.setsockopt(zmq.LINGER, 0)
    sock.connect(port)
    sock.RCVTIMEO = RECV_TIMEOUT_MS
    return sock


def main() -> int:
    global running, frames_received, samples_converted

    parser = argparse.ArgumentParser(
        description="Bridge srsENB ZMQ I/Q to hackrf_transfer stdin (int8 I/Q).")
    parser.add_argument("-p", "--port", default=DEFAULT_TX_PORT,
                        help="srsENB ZMQ tx_port to receive from "
                             "(default %(default)s)")
    parser.add_argument("-s", "--sample-rate", type=float,
                        default=DEFAULT_SAMPLE_RATE,
                        help="Sample rate in Hz, informational/status only; "
                             "must match base_srate and hackrf -s "
                             "(default %(default)s)")
    parser.add_argument("--peak", type=int, default=DEFAULT_PEAK,
                        help="Target int8 peak for auto-scale, 1-127 "
                             "(default %(default)s)")
    parser.add_argument("--fixed-scale", type=float, default=0.0,
                        help="Use a constant multiply factor instead of "
                             "per-buffer peak normalisation (0 = auto/default)")
    parser.add_argument("--status-interval", type=float, default=5.0,
                        help="Seconds between throughput status lines "
                             "(default %(default)s)")
    args = parser.parse_args()

    peak = max(1, min(127, args.peak))

    signal.signal(signal.SIGINT, _stop)
    signal.signal(signal.SIGTERM, _stop)
    # Let writes to a closed pipe raise BrokenPipeError instead of killing us.
    try:
        signal.signal(signal.SIGPIPE, signal.SIG_IGN)
    except (AttributeError, ValueError):
        pass

    log("[zmq->hackrf] starting bridge")
    log("[zmq->hackrf] connecting REQ socket to %s" % args.port)
    log("[zmq->hackrf] sample-rate %.3f MHz, scale=%s"
        % (args.sample_rate / 1e6,
           ("fixed %.3f" % args.fixed_scale) if args.fixed_scale > 0
           else "auto peak %d" % peak))

    ctx = zmq.Context()
    sock = make_req_socket(ctx, args.port)
    log("[zmq->hackrf] connected, waiting for srsENB ...")

    out = sys.stdout.buffer
    last_status = time.time()

    while running:
        try:
            sock.send(b"REQ", zmq.NOBLOCK)

            if sock.poll(RECV_TIMEOUT_MS):
                data = sock.recv()
                samples = np.frombuffer(data, dtype=np.complex64)
                if samples.size:
                    out.write(float_to_int8(samples, peak, args.fixed_scale))
                    out.flush()
                    frames_received += 1
                    samples_converted += samples.size

                now = time.time()
                if now - last_status >= args.status_interval:
                    log("[zmq->hackrf] %d frames, %.2fM samples (%.1fs signal)"
                        % (frames_received, samples_converted / 1e6,
                           samples_converted / args.sample_rate))
                    last_status = now
            else:
                # Timeout: reset the REQ/REP state machine and retry.
                log("[zmq->hackrf] timeout, waiting for srsENB to (re)start ...")
                sock.close()
                time.sleep(1.0)
                sock = make_req_socket(ctx, args.port)

        except zmq.error.Again:
            sock.close()
            time.sleep(0.5)
            sock = make_req_socket(ctx, args.port)
        except zmq.error.ZMQError as exc:
            log("[zmq->hackrf] ZMQ error: %s" % exc)
            sock.close()
            time.sleep(0.5)
            sock = make_req_socket(ctx, args.port)
        except BrokenPipeError:
            log("[zmq->hackrf] downstream pipe closed (hackrf_transfer gone)")
            break

    log("[zmq->hackrf] stopped. total %d frames, %.2fM samples"
        % (frames_received, samples_converted / 1e6))
    sock.close()
    ctx.term()
    return 0


if __name__ == "__main__":
    sys.exit(main())
