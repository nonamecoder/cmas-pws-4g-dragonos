#!/usr/bin/env python3
"""ZMQ loopback server emulating the srsENB/gNB tx_port (no RF, no hardware).

Binds a ZMQ REP socket and answers every request with one buffer of
complex64 baseband samples (default 11520 = 1 ms at 11.52 Msps), as fast
as the client asks - the same request/reply protocol the real srsRAN zmq
TX implements.  Used by tests/test_bridge_capture.sh to exercise
hackrf/zmq_to_hackrf_pipe.py end to end without a cell or a radio.

Test hooks:
  --odd-bytes N    truncate every reply to N bytes (malformed frames)
  --stall-after N  stall once after N replies (eNB hiccup)
  --stall-secs S   length of that one-shot stall
"""
import argparse
import sys
import time

import numpy as np
import zmq


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("-p", "--bind", default="tcp://127.0.0.1:2100")
    ap.add_argument("-n", "--samples", type=int, default=11520,
                    help="complex64 samples per reply (default 11520)")
    ap.add_argument("--odd-bytes", type=int, default=0,
                    help="truncate each reply to this many bytes")
    ap.add_argument("--stall-after", type=int, default=0,
                    help="after this many replies, stall once")
    ap.add_argument("--stall-secs", type=float, default=7.0,
                    help="duration of the one-shot stall")
    args = ap.parse_args()

    buf = (0.7 * np.exp(2j * np.pi * 0.05
                        * np.arange(args.samples))).astype(np.complex64)
    payload = buf.tobytes()
    if args.odd_bytes:
        payload = payload[:args.odd_bytes]

    ctx = zmq.Context()
    sock = ctx.socket(zmq.REP)
    sock.setsockopt(zmq.LINGER, 0)
    sock.bind(args.bind)
    print("[loopback] REP bound on %s, %d samples/reply (%d bytes)"
          % (args.bind, args.samples, len(payload)), file=sys.stderr)

    n = 0
    t0 = time.time()
    try:
        while True:
            sock.recv()
            n += 1
            if args.stall_after and n == args.stall_after:
                print("[loopback] stalling %.1fs after %d replies ..."
                      % (args.stall_secs, n), file=sys.stderr)
                time.sleep(args.stall_secs)
                print("[loopback] resuming", file=sys.stderr)
            sock.send(payload)
    except KeyboardInterrupt:
        pass
    print("[loopback] done, %d replies in %.1fs" % (n, time.time() - t0),
          file=sys.stderr)


if __name__ == "__main__":
    main()
