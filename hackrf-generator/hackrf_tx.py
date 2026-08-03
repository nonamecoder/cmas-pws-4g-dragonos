#!/usr/bin/env python3
"""
HackRF Transmitter Module
Handles transmission of I/Q samples to HackRF One SDR.

Supports:
- Continuous TX mode (for broadcasting)
- Cyclic buffer mode (for repeated transmission)
- TX gain control
- Frequency control
"""

import numpy as np
import sys
import time
import threading
from typing import Optional, Callable
from dataclasses import dataclass

# Try to import pyhackrf
try:
    from python_hackrf import pyhackrf
    HAS_PYHACKRF = True
except ImportError:
    HAS_PYHACKRF = False
    print("Warning: python_hackrf not installed. Install with: pip install python_hackrf")


@dataclass
class HackRFConfig:
    """HackRF transmission configuration."""
    frequency_hz: float = 715000000      # Center frequency in Hz (default: Band 12 DL)
    sample_rate_hz: float = 7680000      # Sample rate (7.68 MHz for 5MHz LTE)
    tx_gain_db: int = 47                 # TX VGA gain (0-47 dB)
    tx_amp_enable: bool = True           # RF amplifier enable
    baseband_filter_bw_hz: float = 5000000  # Baseband filter bandwidth


class HackRFTransmitter:
    """
    HackRF transmitter for LTE downlink signals.
    
    This class handles:
    - Device initialization
    - Continuous transmission
    - Sample format conversion (complex float -> int8)
    """
    
    def __init__(self, config: Optional[HackRFConfig] = None):
        self.config = config or HackRFConfig()
        self.device = None
        self._initialized = False
        self._tx_thread = None
        self._stop_tx = threading.Event()
        self._sample_buffer = None
        self._cyclic_mode = False
        
    def initialize(self) -> bool:
        """
        Initialize HackRF device.
        
        Returns:
            True if successful, False otherwise
        """
        if not HAS_PYHACKRF:
            print("Error: python_hackrf module not available")
            return False
            
        try:
            # Initialize library
            pyhackrf.pyhackrf_init()
            
            # Open device
            self.device = pyhackrf.pyhackrf_open()
            
            if self.device is None:
                print("Error: Could not open HackRF device")
                return False
            
            # Configure device
            self._configure()
            
            self._initialized = True
            print(f"HackRF initialized:")
            print(f"  Frequency: {self.config.frequency_hz/1e6:.3f} MHz")
            print(f"  Sample Rate: {self.config.sample_rate_hz/1e6:.2f} MHz")
            print(f"  TX Gain: {self.config.tx_gain_db} dB")
            print(f"  RF Amp: {'On' if self.config.tx_amp_enable else 'Off'}")
            
            return True
            
        except Exception as e:
            print(f"Error initializing HackRF: {e}")
            return False
    
    def _configure(self):
        """Configure HackRF parameters."""
        # Sample rate
        self.device.pyhackrf_set_sample_rate(self.config.sample_rate_hz)
        
        # Baseband filter bandwidth
        allowed_bw = pyhackrf.pyhackrf_compute_baseband_filter_bw_round_down_lt(
            int(self.config.baseband_filter_bw_hz)
        )
        self.device.pyhackrf_set_baseband_filter_bandwidth(allowed_bw)
        
        # Frequency
        self.device.pyhackrf_set_freq(self.config.frequency_hz)
        
        # TX gain (IF VGA)
        self.device.pyhackrf_set_txvga_gain(self.config.tx_gain_db)
        
        # RF amplifier
        self.device.pyhackrf_set_amp_enable(self.config.tx_amp_enable)
        
        # Disable antenna power (not needed for TX)
        self.device.pyhackrf_set_antenna_enable(False)
    
    def _float_to_int8(self, samples: np.ndarray) -> np.ndarray:
        """
        Convert complex float samples to int8 interleaved format.
        
        HackRF expects:
        - Interleaved I/Q: [I0, Q0, I1, Q1, ...]
        - Signed 8-bit integers
        - Range: -128 to 127
        
        Args:
            samples: Complex float array (range typically -1 to 1)
            
        Returns:
            int8 array of interleaved I/Q samples
        """
        # Clip to prevent overflow
        clipped = np.clip(samples, -1.0, 1.0)
        
        # Scale to int8 range (use 127 for +1 to avoid asymmetry)
        scaled_real = (np.real(clipped) * 127).astype(np.int8)
        scaled_imag = (np.imag(clipped) * 127).astype(np.int8)
        
        # Interleave
        interleaved = np.empty(len(samples) * 2, dtype=np.int8)
        interleaved[0::2] = scaled_real
        interleaved[1::2] = scaled_imag
        
        return interleaved
    
    def _tx_callback(self, device, buffer, buffer_length, valid_length):
        """Callback function for TX streaming."""
        if self._stop_tx.is_set():
            return -1  # Stop streaming
        
        if self._sample_buffer is None:
            # Fill with zeros if no buffer
            buffer[:] = 0
            return 0
        
        if self._cyclic_mode:
            # Cyclic transmission - loop through buffer
            samples_needed = valid_length // 2  # Complex samples
            
            # Get next chunk from buffer (with wrap-around)
            if not hasattr(self, '_buffer_pos'):
                self._buffer_pos = 0
            
            chunk = np.zeros(samples_needed, dtype=complex)
            buf_len = len(self._sample_buffer)
            
            for i in range(samples_needed):
                chunk[i] = self._sample_buffer[self._buffer_pos % buf_len]
                self._buffer_pos += 1
            
            # Convert to int8
            int8_samples = self._float_to_int8(chunk)
            
        else:
            # One-shot transmission
            int8_samples = self._float_to_int8(self._sample_buffer)
            
            if len(int8_samples) < valid_length:
                # Pad with zeros
                padded = np.zeros(valid_length, dtype=np.int8)
                padded[:len(int8_samples)] = int8_samples
                int8_samples = padded
                self._stop_tx.set()  # Stop after this
            elif len(int8_samples) > valid_length:
                # Truncate
                int8_samples = int8_samples[:valid_length]
        
        # Copy to buffer
        to_copy = min(len(int8_samples), valid_length)
        buffer[:to_copy] = int8_samples[:to_copy]
        
        return 0
    
    def transmit(self, samples: np.ndarray, cyclic: bool = True) -> bool:
        """
        Transmit I/Q samples.
        
        Args:
            samples: Complex float array of samples
            cyclic: If True, repeat transmission in a loop
            
        Returns:
            True if transmission started successfully
        """
        if not self._initialized:
            print("Error: HackRF not initialized")
            return False
        
        self._sample_buffer = samples
        self._cyclic_mode = cyclic
        self._stop_tx.clear()
        
        try:
            # Set up callback
            self.device.set_tx_callback(self._tx_callback)
            
            # Start TX
            result = self.device.pyhackrf_start_tx()
            
            if result != 0:
                print(f"Error starting TX: {result}")
                return False
            
            print(f"Transmission started ({'cyclic' if cyclic else 'one-shot'})")
            print(f"  Samples: {len(samples)}")
            print(f"  Duration: {len(samples)/self.config.sample_rate_hz*1000:.2f} ms")
            
            return True
            
        except Exception as e:
            print(f"Error starting transmission: {e}")
            return False
    
    def transmit_file(self, filename: str, cyclic: bool = True) -> bool:
        """
        Transmit samples from a file.
        
        Args:
            filename: Path to I/Q file (complex float32 binary)
            cyclic: If True, repeat transmission
            
        Returns:
            True if transmission started successfully
        """
        try:
            # Read samples
            raw = np.fromfile(filename, dtype=np.complex64)
            print(f"Loaded {len(raw)} samples from {filename}")
            return self.transmit(raw, cyclic)
        except Exception as e:
            print(f"Error loading file: {e}")
            return False
    
    def stop(self):
        """Stop transmission."""
        self._stop_tx.set()
        
        if self.device:
            try:
                self.device.pyhackrf_stop_tx()
                print("Transmission stopped")
            except:
                pass
    
    def is_transmitting(self) -> bool:
        """Check if currently transmitting."""
        if not self.device:
            return False
        try:
            return self.device.pyhackrf_is_streaming() == 1
        except:
            return False
    
    def close(self):
        """Close HackRF device."""
        self.stop()
        
        if self.device:
            try:
                self.device.pyhackrf_close()
                print("HackRF closed")
            except:
                pass
            self.device = None
            
        if HAS_PYHACKRF:
            try:
                pyhackrf.pyhackrf_exit()
            except:
                pass
                
        self._initialized = False
    
    def set_frequency(self, freq_hz: float):
        """Change frequency during operation."""
        self.config.frequency_hz = freq_hz
        if self.device:
            self.device.pyhackrf_set_freq(freq_hz)
    
    def set_gain(self, gain_db: int):
        """Change TX gain (0-47 dB)."""
        self.config.tx_gain_db = max(0, min(47, gain_db))
        if self.device:
            self.device.pyhackrf_set_txvga_gain(self.config.tx_gain_db)
    
    def __enter__(self):
        """Context manager entry."""
        self.initialize()
        return self
    
    def __exit__(self, exc_type, exc_val, exc_tb):
        """Context manager exit."""
        self.close()


class HackRFRecorder:
    """Record samples to file for later transmission."""
    
    @staticmethod
    def save_samples(samples: np.ndarray, filename: str, format: str = "complex64"):
        """
        Save samples to file.
        
        Args:
            samples: Complex samples
            filename: Output filename
            format: "complex64" (float32 I/Q), "hackrf" (int8 I/Q)
        """
        if format == "complex64":
            samples.astype(np.complex64).tofile(filename)
        elif format == "hackrf":
            # Convert to int8 interleaved
            clipped = np.clip(samples, -1.0, 1.0)
            int8_samples = np.empty(len(samples) * 2, dtype=np.int8)
            int8_samples[0::2] = (np.real(clipped) * 127).astype(np.int8)
            int8_samples[1::2] = (np.imag(clipped) * 127).astype(np.int8)
            int8_samples.tofile(filename)
        else:
            raise ValueError(f"Unknown format: {format}")
        
        print(f"Saved {len(samples)} samples to {filename}")
    
    @staticmethod
    def load_samples(filename: str, format: str = "complex64") -> np.ndarray:
        """Load samples from file."""
        if format == "complex64":
            return np.fromfile(filename, dtype=np.complex64)
        elif format == "hackrf":
            int8_samples = np.fromfile(filename, dtype=np.int8)
            # De-interleave
            real = int8_samples[0::2].astype(np.float32) / 127.0
            imag = int8_samples[1::2].astype(np.float32) / 127.0
            return real + 1j * imag
        else:
            raise ValueError(f"Unknown format: {format}")


# Test
if __name__ == "__main__":
    # Generate test signal
    fs = 7.68e6
    duration = 0.01  # 10ms
    t = np.arange(int(fs * duration)) / fs
    
    # Simple test tone
    test_signal = np.exp(2j * np.pi * 1e6 * t)
    
    print("HackRF Transmitter Test")
    print("-" * 40)
    
    # Try to initialize and transmit
    tx = HackRFTransmitter(HackRFConfig(
        frequency_hz=715e6,
        sample_rate_hz=fs,
        tx_gain_db=40
    ))
    
    if tx.initialize():
        tx.transmit(test_signal, cyclic=True)
        
        try:
            print("Transmitting... Press Ctrl+C to stop")
            while tx.is_transmitting():
                time.sleep(0.1)
        except KeyboardInterrupt:
            print("\nStopping...")
        finally:
            tx.close()
    else:
        print("Could not initialize HackRF")
