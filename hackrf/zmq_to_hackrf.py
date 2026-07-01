#!/usr/bin/env python3
"""
ZMQ-to-HackRF direct-API bridge for srsRAN 4G (srsENB) - OPTIONAL.

This is an alternative to zmq_to_hackrf_pipe.py for setups that prefer driving
the HackRF straight from Python via the ``python_hackrf`` library instead of
piping int8 I/Q into ``hackrf_transfer``.

The pipe bridge (zmq_to_hackrf_pipe.py + hackrf_transfer) is the recommended,
better-tested path on DragonOS and is what hackrf_tx.sh uses.  Reach for this
module only when you specifically want an all-Python transmit loop.

Install the optional dependency with::

    pip3 install python_hackrf

Data path::

    srsENB (ZMQ REP tx_port) -> ZMQ REQ client -> complex64
        -> int8 ring buffer -> HackRF TX callback -> air

DragonOS defaults: PLMN 001-01, CMAS message id 0x1112,
tx_port tcp://127.0.0.1:2000, base_srate 11.52e6, Band 2 EARFCN 650 => 1935 MHz.

FOR AUTHORIZED RESEARCH ONLY - transmit only inside a Faraday cage.
"""

import argparse
import signal
import sys
import threading
import time

import numpy as np
import zmq

try:
    from python_hackrf import pyhackrf
    HAS_HACKRF = True
except ImportError:  # pragma: no cover - optional dependency
    HAS_HACKRF = False

DEFAULT_TX_PORT = "tcp://127.0.0.1:2000"
DEFAULT_FREQ_HZ = 1935e6        # Band 2 EARFCN 650 downlink
DEFAULT_SAMPLE_RATE = 11.52e6
DEFAULT_TX_GAIN = 47            # TX VGA, 0-47 dB


class ZmqToHackrfBridge:
    """Receive srsENB ZMQ I/Q (REQ client) and transmit it via python_hackrf."""

    def __init__(self, port, freq_hz, sample_rate, tx_gain, amp_enable):
        self.port = port
        self.freq_hz = float(freq_hz)
        self.sample_rate = float(sample_rate)
        self.tx_gain = int(tx_gain)
        self.amp_enable = bool(amp_enable)

        self._stop = threading.Event()
        self._dev = None
        self._ctx = None
        self._sock = None
        self._buf = np.empty(0, dtype=np.int8)
        self._lock = threading.Lock()

    # -- helpers ------------------------------------------------------------
    @staticmethod
    def _float_to_int8(samples):
        max_val = float(np.max(np.abs(samples))) if samples.size else 0.0
        scale = (100.0 / max_val) if max_val > 0.0 else 0.0
        real = np.clip(samples.real * scale, -127, 127).astype(np.int8)
        imag = np.clip(samples.imag * scale, -127, 127).astype(np.int8)
        out = np.empty(samples.size * 2, dtype=np.int8)
        out[0::2] = real
        out[1::2] = imag
        return out

    def _make_socket(self):
        sock = self._ctx.socket(zmq.REQ)
        sock.setsockopt(zmq.LINGER, 0)
        sock.connect(self.port)
        sock.RCVTIMEO = 5000
        return sock

    # -- init ---------------------------------------------------------------
    def _init_zmq(self):
        self._ctx = zmq.Context()
        self._sock = self._make_socket()
        print("[zmq] connected REQ socket to %s" % self.port, file=sys.stderr)

    def _init_hackrf(self):
        pyhackrf.pyhackrf_init()
        self._dev = pyhackrf.pyhackrf_open()
        if self._dev is None:
            raise RuntimeError("could not open HackRF device")
        self._dev.pyhackrf_set_sample_rate(self.sample_rate)
        bb_bw = pyhackrf.pyhackrf_compute_baseband_filter_bw_round_down_lt(
            int(self.sample_rate * 0.75))
        self._dev.pyhackrf_set_baseband_filter_bandwidth(bb_bw)
        self._dev.pyhackrf_set_freq(int(self.freq_hz))
        self._dev.pyhackrf_set_txvga_gain(self.tx_gain)
        self._dev.pyhackrf_set_amp_enable(self.amp_enable)
        self._dev.pyhackrf_set_antenna_enable(False)
        print("[hackrf] %.3f MHz, %.2f Msps, TX VGA %d dB, amp %s"
              % (self.freq_hz / 1e6, self.sample_rate / 1e6, self.tx_gain,
                 "on" if self.amp_enable else "off"), file=sys.stderr)

    # -- threads / callbacks ------------------------------------------------
    def _tx_callback(self, device, buffer, buffer_length, valid_length):
        if self._stop.is_set():
            return -1
        with self._lock:
            if self._buf.size >= valid_length:
                buffer[:valid_length] = self._buf[:valid_length].tobytes()
                self._buf = self._buf[valid_length:]
            else:
                buffer[:valid_length] = bytes(valid_length)
        return 0

    def _rx_thread(self):
        max_buf = int(self.sample_rate * 2) * 2  # ~2 s of I/Q
        while not self._stop.is_set():
            try:
                self._sock.send(b"REQ", zmq.NOBLOCK)
                if self._sock.poll(5000):
                    data = self._sock.recv()
                    samples = np.frombuffer(data, dtype=np.complex64)
                    if samples.size:
                        chunk = self._float_to_int8(samples)
                        with self._lock:
                            self._buf = np.concatenate([self._buf, chunk])
                            if self._buf.size > max_buf:
                                self._buf = self._buf[-max_buf:]
                else:
                    self._sock.close()
                    self._sock = self._make_socket()
            except zmq.error.ZMQError:
                self._sock.close()
                time.sleep(0.5)
                self._sock = self._make_socket()

    # -- run ----------------------------------------------------------------
    def run(self):
        if not HAS_HACKRF:
            print("[error] python_hackrf not installed. Install it "
                  "(pip3 install python_hackrf) or use zmq_to_hackrf_pipe.py "
                  "with hackrf_transfer instead.", file=sys.stderr)
            return False
        self._init_zmq()
        self._init_hackrf()

        rx = threading.Thread(target=self._rx_thread, daemon=True)
        rx.start()

        self._dev.set_tx_callback(self._tx_callback)
        if self._dev.pyhackrf_start_tx() != 0:
            print("[error] failed to start HackRF TX", file=sys.stderr)
            return False

        print("[bridge] transmitting - press Ctrl+C to stop", file=sys.stderr)
        try:
            while not self._stop.is_set():
                time.sleep(0.2)
        except KeyboardInterrupt:
            pass
        finally:
            self.stop()
        return True

    def stop(self):
        self._stop.set()
        if self._dev is not None:
            try:
                self._dev.pyhackrf_stop_tx()
                self._dev.pyhackrf_close()
            except Exception:
                pass
        if HAS_HACKRF:
            try:
                pyhackrf.pyhackrf_exit()
            except Exception:
                pass
        if self._sock is not None:
            self._sock.close()
        if self._ctx is not None:
            self._ctx.term()


def main():
    parser = argparse.ArgumentParser(
        description="All-Python ZMQ->HackRF bridge (optional, needs "
                    "python_hackrf).")
    parser.add_argument("-p", "--port", default=DEFAULT_TX_PORT,
                        help="srsENB ZMQ tx_port (default %(default)s)")
    parser.add_argument("-f", "--freq", type=float, default=DEFAULT_FREQ_HZ,
                        help="TX frequency in Hz (default %(default)s)")
    parser.add_argument("-s", "--sample-rate", type=float,
                        default=DEFAULT_SAMPLE_RATE,
                        help="Sample rate in Hz, must match base_srate "
                             "(default %(default)s)")
    parser.add_argument("-g", "--gain", type=int, default=DEFAULT_TX_GAIN,
                        help="TX VGA gain 0-47 dB (default %(default)s)")
    parser.add_argument("--no-amp", action="store_true",
                        help="disable the HackRF RF amplifier")
    args = parser.parse_args()

    bridge = ZmqToHackrfBridge(args.port, args.freq, args.sample_rate,
                               args.gain, not args.no_amp)

    def handler(_sig, _frame):
        bridge.stop()
        sys.exit(0)

    signal.signal(signal.SIGINT, handler)
    signal.signal(signal.SIGTERM, handler)

    sys.exit(0 if bridge.run() else 1)


if __name__ == "__main__":
    main()
