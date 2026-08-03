#!/usr/bin/env python3
"""
CMAS Signal Test Suite

Tests signal generation without requiring HackRF hardware.
Generates signals and analyzes them for correctness.
"""

import numpy as np
import sys
from typing import Tuple

from sib12_encoder import SIB12Encoder, CMASAlertType, decode_sib12_hex
from lte_phy import LTEPHYConfig, LTEWaveformGenerator


def test_sib12_encoding():
    """Test SIB12 encoding/decoding."""
    print("\n" + "="*70)
    print("TEST 1: SIB12 Message Encoding")
    print("="*70)
    
    encoder = SIB12Encoder(CMASAlertType.PRESIDENTIAL_ALERT, serial_number=0x3001)
    
    test_cases = [
        ("PRESIDENTIAL ALERT: This is a test.", "Presidential"),
        ("EMERGENCY ALERT: Severe weather warning!", "Emergency"),
        ("TEST ALERT 123", "Test with numbers"),
    ]
    
    all_pass = True
    for msg, desc in test_cases:
        sib12 = encoder.encode_sib12_per(msg)
        decoded = decode_sib12_hex(sib12.hex())
        
        checks = [
            ("Message ID", decoded['message_id'], 0x1112),
            ("Serial Num", decoded['serial_number'], 0x3001),
            ("Last Segment", decoded.get('is_last_segment'), True),
            ("Segment Num", decoded.get('segment_number'), 0),
        ]
        
        print(f"\n  Test: {desc}")
        print(f"    Message: '{msg}'")
        print(f"    SIB12 Hex: {sib12.hex()}")
        
        for check_name, actual, expected in checks:
            status = "✓" if actual == expected else "✗"
            if actual != expected:
                all_pass = False
            print(f"    {status} {check_name}: {actual} (expected {expected})")
    
    return all_pass


def test_lte_waveform_structure():
    """Test LTE waveform has correct structure."""
    print("\n" + "="*70)
    print("TEST 2: LTE Waveform Structure")
    print("="*70)
    
    config = LTEPHYConfig(pci=1, n_rb_dl=25, dl_earfcn=5010)
    generator = LTEWaveformGenerator(config)
    
    # Generate frame with SIB12
    encoder = SIB12Encoder(CMASAlertType.PRESIDENTIAL_ALERT)
    sib12_data = encoder.encode_sib12_per("PRESIDENTIAL ALERT: Test.")
    
    print("\n  Generating 1 radio frame...")
    waveform = generator.generate_frame(sfn=0, sib12_data=sib12_data)
    
    # Analyze waveform
    sample_rate = 7.68e6
    duration_ms = len(waveform) / sample_rate * 1000
    
    checks = []
    
    # Check 1: Duration should be ~10ms
    duration_ok = 9.5 <= duration_ms <= 12.0
    checks.append(("Duration ~10ms", duration_ok, f"{duration_ms:.2f} ms"))
    
    # Check 2: Peak amplitude should be normalized
    peak = np.max(np.abs(waveform))
    peak_ok = 0.5 <= peak <= 1.0
    checks.append(("Peak amplitude", peak_ok, f"{peak:.4f}"))
    
    # Check 3: Signal has power
    power = np.mean(np.abs(waveform)**2)
    power_ok = power > 0.01
    checks.append(("Signal power", power_ok, f"{power:.4f}"))
    
    # Check 4: Not all zeros
    nonzero_ok = np.count_nonzero(waveform) > len(waveform) * 0.1
    checks.append(("Non-zero content", nonzero_ok, f"{np.count_nonzero(waveform)} samples"))
    
    # Check 5: No NaN or Inf
    finite_ok = np.all(np.isfinite(waveform))
    checks.append(("All finite values", finite_ok, "Yes" if finite_ok else "No"))
    
    print(f"\n  Waveform Statistics:")
    print(f"    Samples: {len(waveform)}")
    print(f"    Duration: {duration_ms:.2f} ms")
    print(f"    Peak: {peak:.4f}")
    print(f"    RMS Power: {np.sqrt(power):.4f}")
    
    print(f"\n  Verification:")
    all_pass = True
    for name, passed, value in checks:
        status = "✓" if passed else "✗"
        if not passed:
            all_pass = False
        print(f"    {status} {name}: {value}")
    
    return all_pass


def test_signal_continuous():
    """Test continuous signal generation."""
    print("\n" + "="*70)
    print("TEST 3: Continuous Signal Generation")
    print("="*70)
    
    config = LTEPHYConfig(pci=42, n_rb_dl=25, dl_earfcn=1950)
    generator = LTEWaveformGenerator(config)
    
    encoder = SIB12Encoder(CMASAlertType.AMBER_ALERT)
    sib12_data = encoder.encode_sib12_per("AMBER ALERT: Missing child.")
    
    print("\n  Generating 100ms of continuous signal...")
    waveform = generator.generate_continuous(
        duration_sec=0.1,
        sib12_data=sib12_data,
        start_sfn=0
    )
    
    # Should be ~10 frames
    expected_samples = int(0.1 * 7.68e6)
    actual_samples = len(waveform)
    
    print(f"\n  Expected samples: ~{expected_samples}")
    print(f"  Actual samples: {actual_samples}")
    
    # Check consistency
    duration_ok = abs(actual_samples - expected_samples) < 1000
    
    status = "✓" if duration_ok else "✗"
    print(f"  {status} Sample count correct")
    
    return duration_ok


def test_hackrf_format():
    """Test HackRF int8 format conversion."""
    print("\n" + "="*70)
    print("TEST 4: HackRF int8 Format Conversion")
    print("="*70)
    
    # Generate a simple signal
    t = np.linspace(0, 0.001, 7680)  # 1ms at 7.68MHz
    signal = np.exp(2j * np.pi * 1e6 * t) * 0.5  # 1MHz tone, 0.5 amplitude
    
    # Convert to int8
    clipped = np.clip(signal, -1.0, 1.0)
    int8_samples = np.empty(len(signal) * 2, dtype=np.int8)
    int8_samples[0::2] = (np.real(clipped) * 127).astype(np.int8)
    int8_samples[1::2] = (np.imag(clipped) * 127).astype(np.int8)
    
    # Verify conversion
    print(f"\n  Original signal: {len(signal)} complex samples")
    print(f"  Int8 output: {len(int8_samples)} bytes (interleaved I/Q)")
    
    # Check range
    max_val = np.max(np.abs(int8_samples))
    min_val = np.min(int8_samples)
    
    range_ok = max_val <= 127 and min_val >= -128
    
    print(f"  Max value: {max_val} (should be <= 127)")
    print(f"  Min value: {min_val} (should be >= -128)")
    
    status = "✓" if range_ok else "✗"
    print(f"\n  {status} int8 range correct")
    
    return range_ok


def test_all_alert_types():
    """Test all CMAS alert types."""
    print("\n" + "="*70)
    print("TEST 5: All CMAS Alert Types")
    print("="*70)
    
    alert_types = [
        (CMASAlertType.PRESIDENTIAL_ALERT, "Presidential", 0x1112),
        (CMASAlertType.EXTREME_THREAT, "Extreme", 0x1113),
        (CMASAlertType.SEVERE_THREAT, "Severe", 0x1114),
        (CMASAlertType.AMBER_ALERT, "AMBER", 0x1115),
        (CMASAlertType.RMT_TEST, "Test", 0x1116),
        (CMASAlertType.EXERCISE_ALERT, "Exercise", 0x1117),
    ]
    
    all_pass = True
    print()
    
    for alert_type, name, expected_id in alert_types:
        encoder = SIB12Encoder(alert_type)
        sib12 = encoder.encode_sib12_per(f"{name} ALERT: Test.")
        decoded = decode_sib12_hex(sib12.hex())
        
        match = decoded['message_id'] == expected_id
        status = "✓" if match else "✗"
        if not match:
            all_pass = False
        
        print(f"  {status} {name}: 0x{decoded['message_id']:04X} (expected 0x{expected_id:04X})")
    
    return all_pass


def generate_test_files():
    """Generate test signal files for analysis."""
    print("\n" + "="*70)
    print("TEST 6: Generate Test Signal Files")
    print("="*70)
    
    config = LTEPHYConfig(pci=1, n_rb_dl=25, dl_earfcn=5010)
    generator = LTEWaveformGenerator(config)
    
    encoder = SIB12Encoder(CMASAlertType.PRESIDENTIAL_ALERT)
    sib12_data = encoder.encode_sib12_per("PRESIDENTIAL ALERT: Test message.")
    
    print("\n  Generating 100ms test signal...")
    waveform = generator.generate_continuous(
        duration_sec=0.1,
        sib12_data=sib12_data,
        start_sfn=0
    )
    
    # Save as complex float for analysis
    filename_cf = "test_100ms_complex.iq"
    waveform.astype(np.complex64).tofile(filename_cf)
    print(f"  Saved: {filename_cf} ({len(waveform)*8/1024:.1f} KB)")
    
    # Save as HackRF int8 format
    clipped = np.clip(waveform, -1.0, 1.0)
    int8_samples = np.empty(len(waveform) * 2, dtype=np.int8)
    int8_samples[0::2] = (np.real(clipped) * 127).astype(np.int8)
    int8_samples[1::2] = (np.imag(clipped) * 127).astype(np.int8)
    
    filename_hackrf = "test_100ms_hackrf.iq"
    int8_samples.tofile(filename_hackrf)
    print(f"  Saved: {filename_hackrf} ({len(int8_samples)/1024:.1f} KB)")
    
    # Also save SIB12 data
    filename_sib12 = "test_sib12.bin"
    with open(filename_sib12, 'wb') as f:
        f.write(sib12_data)
    print(f"  Saved: {filename_sib12} ({len(sib12_data)} bytes)")
    
    print(f"\n  Files ready for analysis with:")
    print(f"    - GNU Radio")
    print(f"    - MATLAB")
    print(f"    - Python (numpy.fromfile)")
    
    return True


def main():
    """Run all tests."""
    print("\n" + "="*70)
    print("CMAS-HackRF Signal Test Suite")
    print("="*70)
    print("\nThis test suite verifies signal generation without hardware.")
    print("It does NOT transmit any signals.")
    
    tests = [
        ("SIB12 Encoding", test_sib12_encoding),
        ("LTE Waveform Structure", test_lte_waveform_structure),
        ("Continuous Signal", test_signal_continuous),
        ("HackRF Format", test_hackrf_format),
        ("All Alert Types", test_all_alert_types),
        ("Generate Test Files", generate_test_files),
    ]
    
    results = []
    
    for name, test_func in tests:
        try:
            passed = test_func()
            results.append((name, passed))
        except Exception as e:
            print(f"\n  ERROR in {name}: {e}")
            results.append((name, False))
    
    # Summary
    print("\n" + "="*70)
    print("TEST SUMMARY")
    print("="*70)
    
    all_passed = True
    for name, passed in results:
        status = "PASS" if passed else "FAIL"
        symbol = "✓" if passed else "✗"
        print(f"  {symbol} {name}: {status}")
        if not passed:
            all_passed = False
    
    print()
    if all_passed:
        print("ALL TESTS PASSED ✓")
        print("The tool should work correctly with HackRF hardware.")
        return 0
    else:
        print("SOME TESTS FAILED ✗")
        print("Please review the errors above.")
        return 1


if __name__ == "__main__":
    sys.exit(main())
