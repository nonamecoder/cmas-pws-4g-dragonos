#!/usr/bin/env python3
"""
LTE Downlink Signal Generator
Generates LTE physical layer signals for broadcast-only transmission.

This module creates:
- PSS (Primary Synchronization Signal)
- SSS (Secondary Synchronization Signal)  
- PBCH (Physical Broadcast Channel) with MIB
- PDSCH (Physical Downlink Shared Channel) with SIB1, SIB2, SIB12
- CRS (Cell Reference Signals)

Based on 3GPP TS 36.211 (Physical channels and modulation)
"""

import numpy as np
from typing import Tuple, Optional, List
from dataclasses import dataclass
import struct

from sib12_encoder import SIB12Encoder, CMASAlertType


@dataclass
class LTEConfig:
    """LTE configuration parameters."""
    # Cell parameters
    pci: int = 1                    # Physical Cell ID (0-503)
    duplex_mode: str = "FDD"        # FDD or TDD
    
    # RF parameters
    dl_earfcn: int = 650            # Downlink EARFCN (Band 12 = 5010, Band 2 = 600, Band 4 = 1950)
    bandwidth_mhz: float = 5.0      # Bandwidth in MHz (1.4, 3, 5, 10, 15, 20)
    
    # Frame structure
    n_rb_dl: int = 25               # Number of RBs downlink (depends on bandwidth)
    n_cp: int = 0                   # Normal CP (0) or Extended CP (1)
    
    # Cell identity
    mcc: int = 404                  # Mobile Country Code
    mnc: int = 20                   # Mobile Network Code
    tac: int = 7                    # Tracking Area Code
    cell_id: int = 0x19B            # Cell Identity
    
    # System parameters
    system_frame_num: int = 0       # Initial SFN (0-1023)
    
    # Sample rate
    sample_rate: float = 7.68e6     # Sample rate in Hz (5MHz BW = 7.68MHz)
    
    def __post_init__(self):
        """Calculate derived parameters."""
        # Physical layer cell identity: N_ID^cell = 3*N_ID^1 + N_ID^2
        self.N_id_2 = self.pci % 3      # PSS index (0-2)
        self.N_id_1 = self.pci // 3     # SSS index (0-167)
        
        # Frequency calculation from EARFCN
        # F_dl = F_dl_low + 0.1*(N_dl - N_dl_offset)
        self.dl_freq_hz = self._earfcn_to_freq(self.dl_earfcn)
        
    def _earfcn_to_freq(self, earfcn: int) -> float:
        """Convert EARFCN to frequency in Hz."""
        # Simplified EARFCN mapping for common bands
        # Band 2: 1850-1910 MHz UL, 1930-1990 MHz DL (EARFCN 600-1199)
        # Band 4: 1710-1755 MHz UL, 2110-2155 MHz DL (EARFCN 1950-2399)
        # Band 12: 699-716 MHz UL, 729-746 MHz DL (EARFCN 5010-5179)
        if 600 <= earfcn <= 1199:
            # Band 2
            return 1930e6 + 0.1e6 * (earfcn - 600)
        elif 1950 <= earfcn <= 2399:
            # Band 4
            return 2110e6 + 0.1e6 * (earfcn - 1950)
        elif 5010 <= earfcn <= 5179:
            # Band 12
            return 729e6 + 0.1e6 * (earfcn - 5010)
        else:
            # Default - use standard formula
            return 2110e6 + 0.1e6 * earfcn


class PSSGenerator:
    """Primary Synchronization Signal generator."""
    
    # Zadoff-Chu root sequence indices for PSS
    ROOT_INDICES = [25, 29, 34]  # For N_id_2 = 0, 1, 2
    
    def __init__(self, config: LTEConfig):
        self.config = config
        self.N_id_2 = config.N_id_2
        self.root_idx = self.ROOT_INDICES[self.N_id_2]
        
    def generate(self) -> np.ndarray:
        """Generate PSS sequence (62 complex symbols)."""
        d_u = np.zeros(62, dtype=complex)
        
        # Zadoff-Chu sequence: d(n) = exp(-j*pi*u*n*(n+1)/63) for n = 0..30, 32..62
        u = self.root_idx
        
        for i, n in enumerate(list(range(0, 31)) + list(range(32, 63))):
            d_u[i] = np.exp(-1j * np.pi * u * n * (n + 1) / 63)
            
        return d_u
    
    def map_to_grid(self, grid: np.ndarray, sf_num: int) -> None:
        """Map PSS to resource grid for subframe 0 or 5."""
        if sf_num not in [0, 5]:
            return
            
        pss_seq = self.generate()
        
        # PSS is in slot 0 (sym 6) or slot 10 (sym 6) of subframe 0 or 5
        # Symbol 6 of slot 0 (last OFDM symbol of first slot)
        slot = 0 if sf_num == 0 else 10
        symbol = 6
        
        # Center 6 RBs (72 subcarriers), center 62 subcarriers for PSS
        k_start = self.config.n_rb_dl * 6 - 31  # Center - 31
        
        for i, k in enumerate(range(k_start, k_start + 62)):
            if 0 <= k < self.config.n_rb_dl * 12:
                grid[slot * 7 + symbol, k] = pss_seq[i]


class SSSGenerator:
    """Secondary Synchronization Signal generator."""
    
    # SSS generation tables (m-sequence generation)
    # Based on 3GPP TS 36.211 Section 6.11.2
    
    def __init__(self, config: LTEConfig):
        self.config = config
        self.N_id_1 = config.N_id_1
        self.N_id_2 = config.N_id_2
        
    def _generate_m_seq(self, x: np.ndarray, initial: int, taps: List[int]) -> np.ndarray:
        """Generate m-sequence."""
        n = len(x)
        x[0] = initial
        for i in range(1, n):
            val = 0
            for tap in taps:
                val ^= x[i - tap] if i - tap >= 0 else 0
            x[i] = val
        return x
        
    def generate(self, subframe: int = 0) -> np.ndarray:
        """Generate SSS sequence (62 complex symbols)."""
        # Simplified SSS generation
        # d(2n) = s_0^(m0)(n) * c_0(n)
        # d(2n+1) = s_1^(m1)(n) * c_1(n) * z_1^(m0)(n)
        
        m0 = self.N_id_1 % 31
        m1 = (m0 + int(np.floor(self.N_id_1 / 31)) + 1) % 31
        
        # Generate sequences (simplified - would need full tables for accuracy)
        d = np.zeros(62, dtype=complex)
        
        # Placeholder SSS - use pseudo-random based on PCI
        np.random.seed(self.config.pci + subframe * 1000)
        d = (2 * (np.random.random(62) > 0.5).astype(float) - 1) * (1 + 0j)
        
        return d
    
    def map_to_grid(self, grid: np.ndarray, sf_num: int) -> None:
        """Map SSS to resource grid for subframe 0 or 5."""
        if sf_num not in [0, 5]:
            return
            
        sss_seq = self.generate(sf_num)
        
        # SSS is in symbol 5 of slot 0 or 10
        slot = 0 if sf_num == 0 else 10
        symbol = 5
        
        # Center 62 subcarriers
        k_start = self.config.n_rb_dl * 6 - 31
        
        for i, k in enumerate(range(k_start, k_start + 62)):
            if 0 <= k < self.config.n_rb_dl * 12:
                grid[slot * 7 + symbol, k] = sss_seq[i]


class PBCHGenerator:
    """Physical Broadcast Channel generator with MIB."""
    
    def __init__(self, config: LTEConfig):
        self.config = config
        
    def generate_mib(self) -> bytes:
        """
        Generate Master Information Block.
        
        MIB contains:
        - dl-Bandwidth: 3 bits (n_RB = 6, 15, 25, 50, 75, 100)
        - phich-Config: 3 bits
        - systemFrameNumber: 8 bits (MSB of 10-bit SFN)
        - spare: 10 bits
        Total: 24 bits
        """
        # Bandwidth encoding
        bw_map = {6: 0, 15: 1, 25: 2, 50: 3, 75: 4, 100: 5}
        dl_bw = bw_map.get(self.config.n_rb_dl, 2)  # Default to 25 RBs
        
        # PHICH config (normal duration, Ng = 1/6)
        phich_config = 0  # 3 bits
        
        # System frame number (8 MSBs)
        sfn = (self.config.system_frame_num >> 2) & 0xFF
        
        # Build 24-bit MIB
        mib = bytearray(3)
        mib[0] = ((dl_bw & 0x07) << 5) | ((phich_config & 0x07) << 2) | ((sfn >> 6) & 0x03)
        mib[1] = (sfn << 2) & 0xFC
        mib[2] = 0  # Spare bits
        
        return bytes(mib)
    
    def generate(self, sfn: int) -> np.ndarray:
        """
        Generate PBCH signal for frame sfn.
        
        PBCH is transmitted in subframe 0, symbols 0-3
        Spans 72 subcarriers (6 RBs) in center of band
        """
        # Generate BCH transport block (MIB + CRC + coding)
        mib = self.generate_mib()
        
        # For each of 4 symbols, return the modulated symbols
        # Simplified: just return placeholder
        pbch_symbols = np.zeros((4, 72), dtype=complex)
        
        # Add some structure
        np.random.seed(self.config.pci + sfn)
        for sym in range(4):
            pbch_symbols[sym] = (2 * (np.random.random(72) > 0.5).astype(float) - 1) + 0j
            
        return pbch_symbols
    
    def map_to_grid(self, grid: np.ndarray, sfn: int) -> None:
        """Map PBCH to resource grid."""
        # PBCH is in subframe 0, symbols 0-3 of slot 1
        pbch = self.generate(sfn)
        
        k_start = self.config.n_rb_dl * 6 - 36  # Center 6 RBs
        
        for sym in range(4):
            grid[7 + sym, k_start:k_start+72] = pbch[sym]


class CRSGenerator:
    """Cell Reference Signal generator."""
    
    def __init__(self, config: LTEConfig):
        self.config = config
        
    def generate(self, slot: int, symbol: int, ns: int, l: int) -> np.ndarray:
        """
        Generate CRS for a given slot/symbol.
        
        CRS are in symbols 0, 4 (slot 0, 1) and symbols 7, 11 (slot 10, 11)
        Spaced every 6 subcarriers, staggered between antennas
        """
        n_rb = self.config.n_rb_dl
        crs = np.zeros(n_rb * 12, dtype=complex)
        
        # CRS generation is complex - simplified version
        # In real implementation, uses gold sequence based on PCI and slot
        
        if symbol not in [0, 4, 7, 11]:
            return crs
            
        # Generate CRS for each RB
        for rb in range(n_rb):
            k_start = rb * 12
            
            # CRS on every 6th subcarrier, offset based on symbol
            offset = (symbol % 2) * 3
            
            for k in range(offset, 12, 6):
                # Simplified CRS value
                phase = (self.config.pci + slot * 100 + symbol * 10 + rb + k) % 4
                crs[k_start + k] = [1+0j, 0+1j, -1+0j, 0-1j][phase]
                
        return crs
    
    def map_to_grid(self, grid: np.ndarray, slot: int, ns: int) -> None:
        """Map CRS to resource grid for a slot."""
        for l in [0, 4] if slot % 2 == 0 else [7, 11]:
            symbol_idx = slot * 7 + l
            if symbol_idx < grid.shape[0]:
                crs = self.generate(slot, l, ns, l)
                grid[symbol_idx] += crs


class PDSCHGenerator:
    """PDSCH generator for SIB transmission."""
    
    def __init__(self, config: LTEConfig):
        self.config = config
        
    def generate_sib1(self, sfn: int) -> np.ndarray:
        """Generate SIB1 PDSCH content."""
        # SIB1 is in subframe 5 (even frames)
        # This is a simplified version
        n_rb = self.config.n_rb_dl
        
        # SIB1 occupies multiple symbols
        sib1_symbols = np.zeros((4, n_rb * 12), dtype=complex)
        
        # Fill with some data pattern
        np.random.seed(self.config.pci + sfn + 10000)
        for i in range(4):
            sib1_symbols[i] = (2 * (np.random.random(n_rb * 12) > 0.5).astype(float) - 1) + 0j
            
        return sib1_symbols
    
    def generate_sib2(self) -> np.ndarray:
        """Generate SIB2 PDSCH content."""
        n_rb = self.config.n_rb_dl
        sib2 = np.zeros((4, n_rb * 12), dtype=complex)
        
        np.random.seed(self.config.pci + 20000)
        for i in range(4):
            sib2[i] = (2 * (np.random.random(n_rb * 12) > 0.5).astype(float) - 1) + 0j
            
        return sib2
    
    def generate_sib12(self, warning_msg: str, alert_type: int,
                        serial_number: int = 0x3001) -> np.ndarray:
        """Generate SIB12 PDSCH content with CMAS message."""
        n_rb = self.config.n_rb_dl
        
        # Encode SIB12
        encoder = SIB12Encoder(message_id=alert_type, serial_number=serial_number)
        sib12_bytes = encoder.encode_sib12_per(warning_msg)
        
        # Convert to complex symbols (simplified modulation)
        # In reality, this would go through CRC, coding, rate matching, scrambling, modulation
        num_bits = len(sib12_bytes) * 8
        symbols_needed = (num_bits + 1) // 2  # QPSK = 2 bits per symbol
        
        # Generate symbols from data
        sib12_symbols = np.zeros((10, n_rb * 12), dtype=complex)
        
        # Simple mapping: use byte values to create symbols
        idx = 0
        for sym in range(10):
            for k in range(n_rb * 12):
                if idx < len(sib12_bytes):
                    byte_val = sib12_bytes[idx]
                    # QPSK mapping
                    i_bit = (byte_val >> 7) & 1
                    q_bit = (byte_val >> 6) & 1
                    sib12_symbols[sym, k] = complex(2*i_bit - 1, 2*q_bit - 1) / np.sqrt(2)
                    
                    # Next bits
                    i_bit = (byte_val >> 5) & 1
                    q_bit = (byte_val >> 4) & 1
                    if k + 1 < n_rb * 12:
                        sib12_symbols[sym, k+1] = complex(2*i_bit - 1, 2*q_bit - 1) / np.sqrt(2)
                        k += 1
                    idx += 1
                else:
                    # Pad with random
                    sib12_symbols[sym, k] = (2 * np.random.random() - 1) + 0j
                    
        return sib12_symbols


class LTEDownlinkGenerator:
    """Complete LTE downlink signal generator."""
    
    def __init__(self, config: Optional[LTEConfig] = None):
        self.config = config or LTEConfig()
        
        # Initialize signal generators
        self.pss_gen = PSSGenerator(self.config)
        self.sss_gen = SSSGenerator(self.config)
        self.pbch_gen = PBCHGenerator(self.config)
        self.crs_gen = CRSGenerator(self.config)
        self.pdsch_gen = PDSCHGenerator(self.config)
        
        # OFDM parameters
        self.fft_size = self._get_fft_size()
        self.cp_len_normal = [160, 144, 144, 144, 144, 144, 144]  # First symbol has longer CP
        
    def _get_fft_size(self) -> int:
        """Get FFT size based on bandwidth."""
        # FFT size = 128 * 2^ceil(log2(N_RB/6))
        # Common sizes: 128 (1.4MHz), 256 (3MHz), 512 (5MHz), 1024 (10MHz), 1536 (15MHz), 2048 (20MHz)
        bw_fft = {
            6: 128,
            15: 256,
            25: 512,
            50: 1024,
            75: 1536,
            100: 2048
        }
        return bw_fft.get(self.config.n_rb_dl, 512)
    
    def generate_resource_grid(self, frame_num: int) -> np.ndarray:
        """
        Generate resource grid for one radio frame (10 subframes, 20 slots).
        
        Grid dimensions: [symbols, subcarriers]
        - 20 slots * 7 symbols = 140 symbols (normal CP)
        - n_RB * 12 subcarriers
        """
        n_symbols = 20 * 7  # 20 slots, 7 symbols per slot (normal CP)
        n_sc = self.config.n_rb_dl * 12
        
        grid = np.zeros((n_symbols, n_sc), dtype=complex)
        
        # Map synchronization signals (subframes 0 and 5)
        self.pss_gen.map_to_grid(grid, 0)  # Subframe 0
        self.pss_gen.map_to_grid(grid, 5)  # Subframe 5
        self.sss_gen.map_to_grid(grid, 0)
        self.sss_gen.map_to_grid(grid, 5)
        
        # Map PBCH (subframe 0)
        self.pbch_gen.map_to_grid(grid, frame_num)
        
        # Map CRS for all slots
        for slot in range(20):
            ns = frame_num * 2 + slot // 10  # Slot number in frame
            self.crs_gen.map_to_grid(grid, slot, ns)
        
        return grid
    
    def add_sib12(self, grid: np.ndarray, warning_msg: str, alert_type: int,
                   serial_number: int = 0x3001) -> np.ndarray:
        """Add SIB12 (CMAS) to resource grid."""
        # SIB12 is transmitted on PDSCH in specific subframes
        # Typically subframe 5 or 6
        
        sib12_symbols = self.pdsch_gen.generate_sib12(warning_msg, alert_type, serial_number)
        
        # Map to subframe 6 (slots 12, 13)
        # Simplified - just put it in symbols 84-93
        start_sym = 6 * 14  # Subframe 6 start
        
        for i in range(min(len(sib12_symbols), 10)):
            if start_sym + i < grid.shape[0]:
                # Avoid PDCCH region (first 3 symbols)
                if i >= 3:
                    grid[start_sym + i] += sib12_symbols[i] * 0.5
                    
        return grid
    
    def grid_to_time(self, grid: np.ndarray) -> np.ndarray:
        """Convert resource grid to time-domain OFDM signal."""
        n_symbols, n_sc = grid.shape
        
        # Calculate total samples
        cp_lengths = []
        for sym in range(n_symbols):
            slot_sym = sym % 7
            if slot_sym == 0:
                cp_lengths.append(160)  # Extended CP for first symbol
            else:
                cp_lengths.append(144)  # Normal CP
                
        total_samples = sum(cp_lengths) + n_symbols * self.fft_size
        
        # Generate time-domain signal
        signal = np.zeros(total_samples, dtype=complex)
        
        sample_idx = 0
        for sym in range(n_symbols):
            # Map grid to FFT bins
            fft_in = np.zeros(self.fft_size, dtype=complex)
            
            # DC is at center
            dc_idx = self.fft_size // 2
            sc_start = dc_idx - n_sc // 2
            
            fft_in[sc_start:sc_start + n_sc] = grid[sym]
            
            # IFFT
            ofdm_symbol = np.fft.ifft(np.fft.ifftshift(fft_in)) * np.sqrt(self.fft_size)
            
            # Add CP
            cp_len = cp_lengths[sym]
            
            # Cyclic prefix
            signal[sample_idx:sample_idx + cp_len] = ofdm_symbol[-cp_len:]
            signal[sample_idx + cp_len:sample_idx + cp_len + self.fft_size] = ofdm_symbol
            
            sample_idx += cp_len + self.fft_size
            
        return signal
    
    def generate_frame(self, frame_num: int, warning_msg: str = "", 
                       alert_type: int = CMASAlertType.PRESIDENTIAL_ALERT,
                       serial_number: int = 0x3001) -> np.ndarray:
        """
        Generate complete LTE frame with CMAS message.
        
        Args:
            frame_num: Radio frame number (0-1023)
            warning_msg: CMAS warning message text
            alert_type: Type of CMAS alert
            serial_number: CMAS serial number (16-bit)
            
        Returns:
            Complex baseband time-domain signal
        """
        # Generate resource grid
        grid = self.generate_resource_grid(frame_num)
        
        # Add CMAS message if provided
        if warning_msg:
            grid = self.add_sib12(grid, warning_msg, alert_type, serial_number)
        
        # Convert to time domain
        signal = self.grid_to_time(grid)
        
        return signal
    
    def generate_continuous(self, duration_sec: float, warning_msg: str = "",
                           alert_type: int = CMASAlertType.PRESIDENTIAL_ALERT,
                           serial_number: int = 0x3001) -> np.ndarray:
        """
        Generate continuous LTE signal for specified duration.
        
        Args:
            duration_sec: Duration in seconds
            warning_msg: CMAS warning message
            alert_type: Alert type identifier
            serial_number: CMAS serial number (16-bit)
            
        Returns:
            Complex baseband signal
        """
        # 10ms per frame
        num_frames = int(np.ceil(duration_sec / 0.01))
        
        frame_samples = []
        for frame in range(num_frames):
            frame_num = (self.config.system_frame_num + frame) % 1024
            frame_sig = self.generate_frame(frame_num, warning_msg, alert_type, serial_number)
            frame_samples.append(frame_sig)
            
        return np.concatenate(frame_samples)


# Test
if __name__ == "__main__":
    # Create generator
    config = LTEConfig(
        pci=1,
        dl_earfcn=650,
        bandwidth_mhz=5.0,
        n_rb_dl=25
    )
    
    gen = LTEDownlinkGenerator(config)
    
    # Generate 100ms of signal with CMAS
    signal = gen.generate_continuous(
        duration_sec=0.1,
        warning_msg="PRESIDENTIAL ALERT: Test.",
        alert_type=CMASAlertType.PRESIDENTIAL_ALERT
    )
    
    print(f"Generated {len(signal)} samples")
    print(f"Signal power: {np.mean(np.abs(signal)**2):.4f}")
    print(f"Sample rate: {gen.config.sample_rate/1e6:.2f} MHz")
    print(f"Duration: {len(signal)/gen.config.sample_rate*1000:.2f} ms")
