#!/usr/bin/env python3
"""
ZMQ-to-HackRF Bridge for srsENB

Receives I/Q samples from srsENB via ZeroMQ and transmits via HackRF.
This allows using srsRAN's correct 3GPP implementation with HackRF hardware.

Usage:
    # Terminal 1: Start srsENB with ZMQ
    sudo srsenb --rf.device_name=zmq --rf.device_args="tx_port=tcp://127.0.0.1:2000,rx_port=tcp://127.0.0.1:2001,base_srate=11.52e6"
    
    # Terminal 2: Start this bridge
    sudo python3 zmq_to_hackrf.py --freq 729e6 --gain 47
    
    # Or use the wrapper script
    sudo ./cmas_srsran_hackrf.sh
"""

import argparse
import sys
import time
import signal
import threading
import numpy as np
import zmq

# Try to import HackRF
try:
    from python_hackrf import pyhackrf
    HAS_HACKRF = True
except ImportError:
    HAS_HACKRF = False
    print("Warning: python_hackrf not available. Install with: pip install python_hackrf")


class ZMQToHackRFBridge:
    """
    Bridge between srsENB ZMQ output and HackRF TX.
    
    srsENB outputs I/Q samples via ZMQ (complex float).
    This bridge receives them and sends to HackRF (int8).
    """
    
    def __init__(self, 
                 zmq_rx_port: str = "tcp://127.0.0.1:2000",
                 freq_hz: float = 729e6,
                 sample_rate: float = 11.52e6,
                 tx_gain: int = 47,
                 amp_enable: bool = True):
        """
        Initialize the bridge.
        
        Args:
            zmq_rx_port: ZMQ endpoint to receive from srsENB
            freq_hz: HackRF TX frequency in Hz
            sample_rate: Sample rate (must match srsENB!)
            tx_gain: TX VGA gain (0-47 dB)
            amp_enable: Enable RF amplifier
        """
        self.zmq_rx_port = zmq_rx_port
        self.freq_hz = freq_hz
        self.sample_rate = sample_rate
        self.tx_gain = tx_gain
        self.amp_enable = amp_enable
        
        self._stop = threading.Event()
        self._hackrf_device = None
        self._zmq_context = None
        self._zmq_socket = None
        self._sample_buffer = None
        self._buffer_lock = threading.Lock()
        
    def _init_zmq(self) -> bool:
        """Initialize ZMQ receiver."""
        try:
            self._zmq_context = zmq.Context()
            self._zmq_socket = self._zmq_context.socket(zmq.SUB)
            self._zmq_socket.connect(self.zmq_rx_port)
            self._zmq_socket.setsockopt_string(zmq.SUBSCRIBE, '')
            print(f"[ZMQ] Connected to {self.zmq_rx_port}")
            return True
        except Exception as e:
            print(f"[ZMQ] Error: {e}")
            return False
    
    def _init_hackrf(self) -> bool:
        """Initialize HackRF for TX."""
        if not HAS_HACKRF:
            print("[HackRF] python_hackrf not available")
            return False
        
        try:
            pyhackrf.pyhackrf_init()
            self._hackrf_device = pyhackrf.pyhackrf_open()
            
            if self._hackrf_device is None:
                print("[HackRF] Could not open device")
                return False
            
            # Configure
            self._hackrf_device.pyhackrf_set_sample_rate(self.sample_rate)
            
            # Baseband filter
            bb_bw = pyhackrf.pyhackrf_compute_baseband_filter_bw_round_down_lt(
                int(self.sample_rate * 0.75)
            )
            self._hackrf_device.pyhackrf_set_baseband_filter_bandwidth(bb_bw)
            
            # Frequency and gain
            self._hackrf_device.pyhackrf_set_freq(int(self.freq_hz))
            self._hackrf_device.pyhackrf_set_txvga_gain(self.tx_gain)
            self._hackrf_device.pyhackrf_set_amp_enable(self.amp_enable)
            self._hackrf_device.pyhackrf_set_antenna_enable(False)
            
            print(f"[HackRF] Initialized:")
            print(f"  Frequency: {self.freq_hz/1e6:.3f} MHz")
            print(f"  Sample Rate: {self.sample_rate/1e6:.2f} MHz")
            print(f"  TX Gain: {self.tx_gain} dB")
            print(f"  RF Amp: {'On' if self.amp_enable else 'Off'}")
            
            return True
            
        except Exception as e:
            print(f"[HackRF] Error: {e}")
            return False
    
    def _float_to_int8(self, samples: np.ndarray) -> np.ndarray:
        """Convert complex float to int8 interleaved."""
        # Clip to prevent overflow
        clipped = np.clip(samples, -1.0, 1.0)
        
        # Scale and convert
        scaled_real = (np.real(clipped) * 127).astype(np.int8)
        scaled_imag = (np.imag(clipped) * 127).astype(np.int8)
        
        # Interleave
        interleaved = np.empty(len(samples) * 2, dtype=np.int8)
        interleaved[0::2] = scaled_real
        interleaved[1::2] = scaled_imag
        
        return interleaved
    
    def _tx_callback(self, device, buffer, buffer_length, valid_length):
        """Callback for HackRF TX."""
        if self._stop.is_set():
            return -1
        
        with self._buffer_lock:
            if self._sample_buffer is not None and len(self._sample_buffer) >= valid_length:
                # Copy from buffer
                buffer[:valid_length] = self._sample_buffer[:valid_length]
                # Remove used samples
                self._sample_buffer = self._sample_buffer[valid_length:]
            else:
                # Fill with zeros if no data
                buffer[:] = b'\x00' * valid_length
        
        return 0
    
    def _zmq_receiver_thread(self):
        """Thread to receive samples from ZMQ."""
        print("[ZMQ] Receiver thread started")
        
        while not self._stop.is_set():
            try:
                # Receive data from srsENB (non-blocking with timeout)
                if self._zmq_socket.poll(100):  # 100ms timeout
                    data = self._zmq_socket.recv()
                    
                    # Convert bytes to numpy array (complex float)
                    samples = np.frombuffer(data, dtype=np.complex64)
                    
                    # Convert to int8
                    int8_samples = self._float_to_int8(samples)
                    
                    # Add to buffer
                    with self._buffer_lock:
                        if self._sample_buffer is None:
                            self._sample_buffer = int8_samples
                        else:
                            self._sample_buffer = np.concatenate([
                                self._sample_buffer, 
                                int8_samples
                            ])
                        
                        # Keep buffer from growing too large
                        max_buffer = int(self.sample_rate * 2)  # 2 seconds max
                        if len(self._sample_buffer) > max_buffer * 2:  # *2 for I/Q
                            self._sample_buffer = self._sample_buffer[-max_buffer*2:]
                    
            except Exception as e:
                if not self._stop.is_set():
                    print(f"[ZMQ] Receive error: {e}")
        
        print("[ZMQ] Receiver thread stopped")
    
    def run(self):
        """Run the bridge."""
        print("="*60)
        print("ZMQ-to-HackRF Bridge for srsENB")
        print("="*60)
        
        # Initialize
        if not self._init_zmq():
            return False
        
        if not self._init_hackrf():
            return False
        
        # Start ZMQ receiver thread
        zmq_thread = threading.Thread(target=self._zmq_receiver_thread)
        zmq_thread.daemon = True
        zmq_thread.start()
        
        # Start HackRF TX
        try:
            self._hackrf_device.set_tx_callback(self._tx_callback)
            result = self._hackrf_device.pyhackrf_start_tx()
            
            if result != 0:
                print(f"[HackRF] Failed to start TX: {result}")
                return False
            
            print("\n[Bridge] Running - Press Ctrl+C to stop")
            print("Waiting for srsENB to connect...")
            
            # Keep running
            while not self._stop.is_set():
                time.sleep(0.1)
                
                # Print buffer status occasionally
                with self._buffer_lock:
                    if self._sample_buffer is not None:
                        buffer_sec = len(self._sample_buffer) / 2 / self.sample_rate
                        if buffer_sec > 0:
                            print(f"\r[Buffer] {buffer_sec:.2f}s samples buffered", end='', flush=True)
        
        except KeyboardInterrupt:
            print("\n[Bridge] Stopping...")
        
        finally:
            self.stop()
        
        return True
    
    def stop(self):
        """Stop the bridge."""
        self._stop.set()
        
        if self._hackrf_device:
            try:
                self._hackrf_device.pyhackrf_stop_tx()
                self._hackrf_device.pyhackrf_close()
            except:
                pass
        
        if HAS_HACKRF:
            try:
                pyhackrf.pyhackrf_exit()
            except:
                pass
        
        if self._zmq_socket:
            self._zmq_socket.close()
        
        if self._zmq_context:
            self._zmq_context.term()
        
        print("[Bridge] Stopped")


def main():
    parser = argparse.ArgumentParser(
        description='ZMQ-to-HackRF Bridge for srsENB'
    )
    
    parser.add_argument('--zmq-rx', 
                       default='tcp://127.0.0.1:2000',
                       help='ZMQ endpoint to receive from srsENB (default: tcp://127.0.0.1:2000)')
    
    parser.add_argument('-f', '--freq',
                       type=float,
                       default=729e6,
                       help='TX frequency in Hz (default: 729e6 = 729 MHz)')
    
    parser.add_argument('-s', '--sample-rate',
                       type=float,
                       default=11.52e6,
                       help='Sample rate in Hz (default: 11.52e6, must match srsENB!)')
    
    parser.add_argument('-g', '--gain',
                       type=int,
                       default=47,
                       help='TX gain 0-47 dB (default: 47)')
    
    parser.add_argument('--no-amp',
                       action='store_true',
                       help='Disable RF amplifier')
    
    args = parser.parse_args()
    
    # Create bridge
    bridge = ZMQToHackRFBridge(
        zmq_rx_port=args.zmq_rx,
        freq_hz=args.freq,
        sample_rate=args.sample_rate,
        tx_gain=args.gain,
        amp_enable=not args.no_amp
    )
    
    # Handle Ctrl+C
    def signal_handler(sig, frame):
        print("\nReceived Ctrl+C")
        bridge.stop()
        sys.exit(0)
    
    signal.signal(signal.SIGINT, signal_handler)
    
    # Run
    success = bridge.run()
    sys.exit(0 if success else 1)


if __name__ == "__main__":
    main()
