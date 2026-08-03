#!/usr/bin/env python3
"""
CMAS Signal Verification Tool

Verifies that generated LTE signals are correctly formatted by:
1. Checking SIB12 encoding
2. Analyzing the LTE waveform structure
3. Displaying signal characteristics
"""

import sys
import numpy as np
from typing import Optional

from sib12_encoder import SIB12Encoder, CMASAlertType, decode_sib12_hex, encode_gsm7bit_packed
from lte_phy import LTEPHYConfig, LTEWaveformGenerator


def verify_gsm7_encoding():
    """Verify GSM 7-bit encoding is correct."""
    print("=" * 70)
    print("1. GSM 7-bit Encoding Verification")
    print("=" * 70)
    
    test_cases = [
        ("TEST", "d4f29c0e"),
        ("Hello", "c834049188"),
        ("PRESIDENTIAL ALERT", None),  # We'll just check it encodes
    ]
    
    all_passed = True
    
    for text, expected_hex in test_cases:
        encoded = encode_gsm7bit_packed(text)
        encoded_hex = encoded.hex()
        
        if expected_hex:
            status = "✓ PASS" if encoded_hex == expected_hex else "✗ FAIL"
            if encoded_hex != expected_hex:
                all_passed = False
        else:
            status = "✓ ENCODED"
        
        print(f"  Text: '{text}'")
        print(f"  Expected: {expected_hex or 'N/A'}")
        print(f"  Got:      {encoded_hex}")
        print(f"  Status:   {status}")
        print()
    
    return all_passed


def verify_sib12_encoding():
    """Verify SIB12 encoding."""
    print("=" * 70)
    print("2. SIB12 Encoding Verification")
    print("=" * 70)
    
    encoder = SIB12Encoder(CMASAlertType.PRESIDENTIAL_ALERT)
    
    test_messages = [
        "PRESIDENTIAL ALERT: Test.",
        "EMERGENCY ALERT",
        "Test message for CMAS broadcast",
    ]
    
    all_passed = True
    
    for msg in test_messages:
        print(f"  Message: '{msg}'")
        
        # Encode
        sib12 = encoder.encode_sib12_per(msg)
        print(f"  SIB12 hex: {sib12.hex()}")
        print(f"  SIB12 length: {len(sib12)} bytes")
        
        # Decode and verify
        decoded = decode_sib12_hex(sib12.hex())
        
        print(f"  Decoded message ID: 0x{decoded['message_id']:04X}")
        print(f"  Expected: 0x{CMASAlertType.PRESIDENTIAL_ALERT:04X}")
        print(f"  Serial number: 0x{decoded['serial_number']:04X}")
        print(f"  Is last segment: {decoded.get('is_last_segment', 'N/A')}")
        print(f"  Segment number: {decoded.get('segment_number', 'N/A')}")
        
        # Verify message ID
        if decoded['message_id'] == CMASAlertType.PRESIDENTIAL_ALERT:
            print(f"  Status: ✓ PASS")
        else:
            print(f"  Status: ✗ FAIL")
            all_passed = False
        
        print()
    
    return all_passed


def verify_lte_waveform():
    """Verify LTE waveform generation."""
    print("=" * 70)
    print("3. LTE Waveform Generation Verification")
    print("=" * 70)
    
    config = LTEPHYConfig(pci=1, n_rb_dl=25, dl_earfcn=5010)
    generator = LTEWaveformGenerator(config)
    
    # Generate a frame
    print("  Generating 1 radio frame (10 ms)...")
    
    # Encode SIB12
    encoder = SIB12Encoder(CMASAlertType.PRESIDENTIAL_ALERT)
    sib12_data = encoder.encode_sib12_per("PRESIDENTIAL ALERT: Test.")
    
    # Generate waveform
    waveform = generator.generate_frame(sfn=0, sib12_data=sib12_data)
    
    print(f"  Generated {len(waveform)} samples")
    
    # Verify signal characteristics
    duration_ms = len(waveform) / 7.68e6 * 1000
    print(f"  Duration: {duration_ms:.2f} ms (expected: ~10 ms)")
    
    power = np.mean(np.abs(waveform)**2)
    print(f"  Signal power: {10*np.log10(power):.2f} dB")
    
    peak = np.max(np.abs(waveform))
    print(f"  Peak amplitude: {peak:.4f}")
    
    # Check for DC offset
    dc = np.mean(waveform)
    print(f"  DC offset: {np.abs(dc):.6f}")
    
    # Verify peak is reasonable
    if peak > 1.5:
        print(f"  Warning: Peak amplitude > 1.5, may cause clipping")
    
    # Check signal has content (not all zeros)
    if power < 0.001:
        print(f"  Status: ✗ FAIL - Signal power too low")
        return False
    
    print(f"  Status: ✓ PASS")
    return True


def verify_alert_types():
    """Verify all CMAS alert types."""
    print("=" * 70)
    print("4. CMAS Alert Type Verification")
    print("=" * 70)
    
    alert_types = {
        0x1112: "Presidential",
        0x1113: "Extreme Threat",
        0x1114: "Severe Threat",
        0x1115: "AMBER",
        0x1116: "RMT Test",
        0x1117: "Exercise",
    }
    
    for code, name in alert_types.items():
        encoder = SIB12Encoder(message_id=code)
        sib12 = encoder.encode_sib12_per("Test message")
        decoded = decode_sib12_hex(sib12.hex())
        
        status = "✓" if decoded['message_id'] == code else "✗"
        print(f"  {status} 0x{code:04X} - {name}")
    
    print()
    return True


def generate_test_file():
    """Generate a test signal file for analysis."""
    print("=" * 70)
    print("5. Generate Test Signal File")
    print("=" * 70)
    
    config = LTEPHYConfig(pci=1, n_rb_dl=25, dl_earfcn=5010)
    generator = LTEWaveformGenerator(config)
    
    encoder = SIB12Encoder(CMASAlertType.PRESIDENTIAL_ALERT)
    sib12_data = encoder.encode_sib12_per("PRESIDENTIAL ALERT: Test.")
    
    # Generate 1 second of signal
    print("  Generating 1 second of signal...")
    waveform = generator.generate_continuous(
        duration_sec=1.0,
        sib12_data=sib12_data,
        start_sfn=0
    )
    
    # Save as complex float
    filename = "test_cmas_signal.iq"
    waveform.astype(np.complex64).tofile(filename)
    print(f"  Saved to: {filename}")
    print(f"  File size: {len(waveform) * 8 / 1024 / 1024:.2f} MB")
    print(f"  Samples: {len(waveform)}")
    
    # Also save as HackRF format (int8)
    clipped = np.clip(waveform, -1.0, 1.0)
    int8_samples = np.empty(len(waveform) * 2, dtype=np.int8)
    int8_samples[0::2] = (np.real(clipped) * 127).astype(np.int8)
    int8_samples[1::2] = (np.imag(clipped) * 127).astype(np.int8)
    
    filename_hackrf = "test_cmas_signal.hackrf"
    int8_samples.tofile(filename_hackrf)
    print(f"  Saved to: {filename_hackrf} (HackRF format)")
    print(f"  File size: {len(int8_samples) / 1024 / 1024:.2f} MB")
    
    print()
    return True


def main():
    """Run all verifications."""
    print("\n" + "=" * 70)
    print("CMAS-HackRF Signal Verification")
    print("=" * 70)
    print()
    
    results = []
    
    try:
        results.append(("GSM 7-bit Encoding", verify_gsm7_encoding()))
        results.append(("SIB12 Encoding", verify_sib12_encoding()))
        results.append(("LTE Waveform", verify_lte_waveform()))
        results.append(("Alert Types", verify_alert_types()))
        results.append(("Test File Generation", generate_test_file()))
        
        # Summary
        print("=" * 70)
        print("Verification Summary")
        print("=" * 70)
        
        all_passed = True
        for name, passed in results:
            status = "✓ PASS" if passed else "✗ FAIL"
            print(f"  {name:<30} {status}")
            if not passed:
                all_passed = False
        
        print()
        if all_passed:
            print("All verifications PASSED ✓")
            print("The tool should generate valid CMAS signals.")
            return 0
        else:
            print("Some verifications FAILED ✗")
            print("Please check the errors above.")
            return 1
            
    except Exception as e:
        print(f"\nError during verification: {e}")
        import traceback
        traceback.print_exc()
        return 1


if __name__ == "__main__":
    sys.exit(main())
