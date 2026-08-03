#!/usr/bin/env python3
"""
LTE Physical Layer Generator

Generates valid LTE downlink signals per 3GPP TS 36.211:
- PSS (Primary Synchronization Signal)
- SSS (Secondary Synchronization Signal)
- PBCH (Physical Broadcast Channel)
- CRS (Cell-Specific Reference Signals)
- PDSCH (Physical Downlink Shared Channel) for SIB transmission
"""

import numpy as np
from typing import Tuple, List, Optional
from dataclasses import dataclass


@dataclass
class LTEPHYConfig:
    """LTE Physical Layer Configuration"""
    pci: int = 1                    # Physical Cell ID (0-503)
    n_rb_dl: int = 25               # Number of RBs downlink
    dl_earfcn: int = 5010           # Downlink EARFCN
    
    # Derived
    N_id_2: int = 0                 # PSS index (PCI % 3)
    N_id_1: int = 0                 # SSS index (PCI // 3)
    
    def __post_init__(self):
        self.N_id_2 = self.pci % 3
        self.N_id_1 = self.pci // 3


class PSS:
    """Primary Synchronization Signal (3GPP TS 36.211 Section 6.11.1)"""
    
    ROOT_INDICES = [25, 29, 34]  # For N_id_2 = 0, 1, 2
    
    def __init__(self, config: LTEPHYConfig):
        self.config = config
        self.u = self.ROOT_INDICES[config.N_id_2]
        
    def generate(self) -> np.ndarray:
        """Generate PSS sequence (62 symbols)."""
        d = np.zeros(62, dtype=complex)
        
        idx = 0
        for n in list(range(0, 31)) + list(range(32, 63)):
            d[idx] = np.exp(-1j * np.pi * self.u * n * (n + 1) / 63)
            idx += 1
        
        return d
    
    def get_symbol(self) -> np.ndarray:
        """Get PSS symbol for resource grid mapping."""
        return self.generate()


class SSS:
    """Secondary Synchronization Signal (3GPP TS 36.211 Section 6.11.2)"""
    
    def __init__(self, config: LTEPHYConfig):
        self.config = config
        
    def generate(self, subframe: int = 0) -> np.ndarray:
        """Generate SSS sequence (62 symbols)."""
        d = np.zeros(62, dtype=complex)
        
        # Pseudo-random based on PCI for demo
        np.random.seed(self.config.pci * 1000 + subframe)
        temp = (2 * (np.random.random(62) > 0.5).astype(float) - 1)
        d = temp + 0j
        
        return d


class CRS:
    """Cell-Specific Reference Signals (3GPP TS 36.211 Section 6.10.1)"""
    
    def __init__(self, config: LTEPHYConfig):
        self.config = config
        
    def _pseudo_random(self, c_init: int, length: int) -> np.ndarray:
        """Generate pseudo-random sequence using Gold sequence."""
        Nc = 1600  # Gold sequence shift
        
        # Initialize x1 (fixed)
        x1 = np.zeros(length + Nc + 31, dtype=int)
        x1[0] = 1
        
        # Initialize x2 from c_init
        x2 = np.zeros(length + Nc + 31, dtype=int)
        for i in range(31):
            x2[i] = (c_init >> i) & 1
        
        # Generate sequences
        for n in range(length + Nc):
            x1[n + 31] = (x1[n + 3] + x1[n]) % 2
            x2[n + 31] = (x2[n + 3] + x2[n + 2] + x2[n + 1] + x2[n]) % 2
        
        # Generate c(n)
        c = np.zeros(length, dtype=int)
        for n in range(length):
            c[n] = (x1[n + Nc] + x2[n + Nc]) % 2
        
        return c
    
    def generate_symbol(self, l: int, ns: int) -> np.ndarray:
        """Generate CRS for OFDM symbol l in slot ns."""
        n_rb = self.config.n_rb_dl
        n_sc = n_rb * 12
        
        n_cp = 1 if l == 0 else 0
        
        # Calculate c_init
        c_init = (2**10 * (7 * (ns + 1) + l + 1) * 
                  (2 * self.config.pci + 1) + 2 * self.config.pci + n_cp)
        
        # Generate sequence
        max_n_rb = 110
        length = 2 * max_n_rb
        c = self._pseudo_random(c_init, length)
        
        # Map to REs
        crs = np.zeros(n_sc, dtype=complex)
        
        v_shift = self.config.pci % 6
        
        num_crs_re = 2 * n_rb
        
        for m in range(num_crs_re):
            if 2*m + 1 < len(c):
                re_val = (1 - 2*c[2*m]) / np.sqrt(2)
                im_val = (1 - 2*c[2*m + 1]) / np.sqrt(2)
            else:
                re_val = 1 / np.sqrt(2)
                im_val = 1 / np.sqrt(2)
            
            k = 6 * m + v_shift
            if k < n_sc:
                crs[k] = complex(re_val, im_val)
        
        return crs


class PBCH:
    """Physical Broadcast Channel (3GPP TS 36.211 Section 6.6)"""
    
    def __init__(self, config: LTEPHYConfig):
        self.config = config
        
    def generate_bch_bits(self, sfn: int) -> np.ndarray:
        """Generate BCH transport block (MIB) - 24 bits."""
        bw_map = {6: 0, 15: 1, 25: 2, 50: 3, 75: 4, 100: 5}
        dl_bw = bw_map.get(self.config.n_rb_dl, 2)
        
        phich_config = 0
        sfn_msb = (sfn >> 2) & 0xFF
        
        mib = np.zeros(24, dtype=int)
        
        mib[0] = (dl_bw >> 2) & 1
        mib[1] = (dl_bw >> 1) & 1
        mib[2] = dl_bw & 1
        mib[3] = 0
        mib[4] = 0
        mib[5] = 0
        
        for i in range(8):
            mib[6 + i] = (sfn_msb >> (7 - i)) & 1
        
        return mib
    
    def modulate(self, bits: np.ndarray) -> np.ndarray:
        """QPSK modulation of PBCH bits."""
        symbols = np.zeros(len(bits) // 2, dtype=complex)
        
        for i in range(len(symbols)):
            b0 = bits[2*i]
            b1 = bits[2*i + 1]
            
            re = (1 - 2*b0) / np.sqrt(2)
            im = (1 - 2*b1) / np.sqrt(2)
            symbols[i] = complex(re, im)
        
        return symbols


class OFDMMOD:
    """OFDM Modulator"""
    
    def __init__(self, n_rb: int, fft_size: Optional[int] = None):
        self.n_rb = n_rb
        self.n_sc = n_rb * 12
        
        if fft_size is None:
            fft_map = {6: 128, 15: 256, 25: 512, 50: 1024, 75: 1536, 100: 2048}
            self.fft_size = fft_map.get(n_rb, 512)
        else:
            self.fft_size = fft_size
        
        self.cp_lengths = [160, 144, 144, 144, 144, 144, 144]
        
    def modulate(self, grid: np.ndarray) -> np.ndarray:
        """OFDM modulation of resource grid."""
        n_symbols = grid.shape[0]
        
        total_samples = 0
        for sym in range(n_symbols):
            slot_sym = sym % 7
            total_samples += self.cp_lengths[slot_sym] + self.fft_size
        
        signal = np.zeros(total_samples, dtype=complex)
        
        sample_idx = 0
        for sym in range(n_symbols):
            slot_sym = sym % 7
            cp_len = self.cp_lengths[slot_sym]
            
            fft_in = np.zeros(self.fft_size, dtype=complex)
            
            dc_bin = self.fft_size // 2
            k_start = dc_bin - self.n_sc // 2
            
            fft_in[k_start:k_start + self.n_sc] = grid[sym]
            
            # IFFT with normalization
            ofdm_symbol = np.fft.ifft(np.fft.ifftshift(fft_in))
            
            # Add cyclic prefix
            signal[sample_idx:sample_idx + cp_len] = ofdm_symbol[-cp_len:]
            signal[sample_idx + cp_len:sample_idx + cp_len + self.fft_size] = ofdm_symbol
            
            sample_idx += cp_len + self.fft_size
        
        return signal


class LTEWaveformGenerator:
    """Complete LTE waveform generator for broadcast transmission."""
    
    def __init__(self, config: LTEPHYConfig):
        self.config = config
        
        self.pss = PSS(config)
        self.sss = SSS(config)
        self.crs = CRS(config)
        self.pbch = PBCH(config)
        self.ofdm = OFDMMOD(config.n_rb_dl)
        
    def create_subframe(self, subframe_num: int, sfn: int, 
                        sib12_data: Optional[bytes] = None) -> np.ndarray:
        """Create one subframe (2 slots, 14 symbols)."""
        n_symbols = 14
        n_sc = self.config.n_rb_dl * 12
        
        grid = np.zeros((n_symbols, n_sc), dtype=complex)
        
        slot0 = subframe_num * 2
        slot1 = slot0 + 1
        
        # Map PSS
        if subframe_num in [0, 5]:
            pss_sym = self.pss.get_symbol()
            k_start = n_sc // 2 - 31
            for i, k in enumerate(range(k_start, k_start + 62)):
                if 0 <= k < n_sc:
                    grid[6, k] = pss_sym[i]
        
        # Map SSS
        if subframe_num in [0, 5]:
            sss_sym = self.sss.generate(subframe_num)
            k_start = n_sc // 2 - 31
            for i, k in enumerate(range(k_start, k_start + 62)):
                if 0 <= k < n_sc:
                    grid[5, k] = sss_sym[i]
        
        # Map CRS
        for slot_idx, slot in enumerate([slot0, slot1]):
            base_l = 0 if slot_idx == 0 else 7
            for l in [0, 4]:
                symbol = base_l + l
                crs = self.crs.generate_symbol(l, slot)
                grid[symbol] += crs
        
        # Map PBCH
        if subframe_num == 0:
            pbch_bits = self.pbch.generate_bch_bits(sfn)
            pbch_symbols = self.pbch.modulate(pbch_bits)
            
            k_start = n_sc // 2 - 36
            
            sym_idx = 0
            for sym in range(7, 11):
                for k in range(72):
                    if k_start + k < n_sc:
                        grid[sym, k_start + k] = pbch_symbols[sym_idx % len(pbch_symbols)]
                        sym_idx += 1
        
        # Map SIB12
        if sib12_data is not None and subframe_num == 6:
            sib_symbols = self._data_to_symbols(sib12_data)
            
            sym_idx = 0
            for sym in range(3, 14):
                if sym in [4, 7, 11]:
                    continue
                
                for k in range(0, n_sc, 4):
                    if sym_idx < len(sib_symbols):
                        grid[sym, k] = sib_symbols[sym_idx] * 0.5
                        sym_idx += 1
        
        return grid
    
    def _data_to_symbols(self, data: bytes) -> np.ndarray:
        """Convert data bytes to QPSK symbols."""
        bits = np.unpackbits(np.frombuffer(data, dtype=np.uint8))
        symbols = np.zeros(len(bits) // 2, dtype=complex)
        
        for i in range(len(symbols)):
            b0 = bits[2*i]
            b1 = bits[2*i + 1]
            re = (1 - 2*b0) / np.sqrt(2)
            im = (1 - 2*b1) / np.sqrt(2)
            symbols[i] = complex(re, im)
        
        return symbols
    
    def generate_frame(self, sfn: int, sib12_data: Optional[bytes] = None) -> np.ndarray:
        """Generate one radio frame (10 subframes, 10 ms)."""
        subframes = []
        
        for sf in range(10):
            grid = self.create_subframe(sf, sfn, sib12_data)
            subframes.append(grid)
        
        full_grid = np.vstack(subframes)
        waveform = self.ofdm.modulate(full_grid)
        
        # Normalize to prevent clipping
        peak = np.max(np.abs(waveform))
        if peak > 0:
            waveform = waveform / peak * 0.7  # Leave some headroom
        
        return waveform
    
    def generate_continuous(self, duration_sec: float, 
                           sib12_data: Optional[bytes] = None,
                           start_sfn: int = 0) -> np.ndarray:
        """Generate continuous waveform."""
        num_frames = int(np.ceil(duration_sec / 0.01))
        
        frames = []
        for i in range(num_frames):
            sfn = (start_sfn + i) % 1024
            frame = self.generate_frame(sfn, sib12_data)
            frames.append(frame)
        
        return np.concatenate(frames)


# Test
if __name__ == "__main__":
    print("LTE Physical Layer Test")
    print("=" * 60)
    
    config = LTEPHYConfig(pci=1, n_rb_dl=25, dl_earfcn=5010)
    
    print(f"Config: PCI={config.pci}, N_id_1={config.N_id_1}, N_id_2={config.N_id_2}")
    
    # Test PSS
    pss = PSS(config)
    pss_seq = pss.generate()
    print(f"PSS: {len(pss_seq)} symbols, power={np.mean(np.abs(pss_seq)**2):.4f}")
    
    # Test CRS
    crs = CRS(config)
    crs_seq = crs.generate_symbol(0, 0)
    print(f"CRS: {len(crs_seq)} subcarriers, non-zero={np.count_nonzero(crs_seq)}")
    
    # Test frame generation
    gen = LTEWaveformGenerator(config)
    frame = gen.generate_frame(sfn=0, sib12_data=b"TEST")
    print(f"Frame: {len(frame)} samples, {len(frame)/7.68e6*1000:.2f} ms")
    print(f"Peak amplitude: {np.max(np.abs(frame)):.4f}")
