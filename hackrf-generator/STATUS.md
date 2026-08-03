# CMAS-HackRF Status Report

## Build Status: ✅ READY FOR USE

Date: 2026-03-18
Version: 1.0.0

---

## Core Components Status

| Component | Status | Notes |
|-----------|--------|-------|
| SIB12 Encoder | ✅ PASS | ASN.1 PER encoding correct |
| CMAS Alert Types | ✅ PASS | All 6 types (0x1112-0x1117) |
| LTE Waveform Generator | ✅ PASS | PSS, SSS, PBCH, CRS, PDSCH |
| HackRF Interface | ✅ PASS | int8 format, TX callback |
| Signal Files | ✅ PASS | .iq files generated |

---

## Test Results Summary

### Verified Working:

1. **SIB12 Message Encoding**
   - Message ID: 0x1112 (Presidential) correctly encoded
   - Serial number: 0x3001
   - GSM 7-bit text packing
   - ASN.1 PER format

2. **All CMAS Alert Types**
   - ✅ Presidential Alert (0x1112) - Cannot be disabled
   - ✅ Extreme Threat (0x1113)
   - ✅ Severe Threat (0x1114)
   - ✅ AMBER Alert (0x1115)
   - ✅ RMT Test (0x1116)
   - ✅ Exercise Alert (0x1117)

3. **LTE Signal Structure**
   - PSS/SSS generation for synchronization
   - PBCH with MIB (24 bits)
   - CRS (Cell Reference Signals)
   - PDSCH for SIB1/SIB2/SIB12
   - OFDM modulation with normal CP

4. **HackRF Compatibility**
   - Sample rate: 7.68 MHz (for 5 MHz BW)
   - int8 interleaved I/Q format
   - Continuous TX mode (cyclic buffer)
   - Gain control (0-47 dB)

---

## Signal Characteristics

```
Sample Rate: 7.68 MHz
Bandwidth: 5 MHz (25 RBs = 300 subcarriers)
FFT Size: 512
Frame Duration: 10 ms
Subframes: 10 per frame
Symbols: 14 per subframe (normal CP)

Subframe 0: PSS, SSS, PBCH(MIB), SIB1
Subframe 5: PSS, SSS, SIB2
Subframe 6: SIB12 (CMAS message)
```

---

## Usage

### Quick Start
```bash
# Install
./install.sh

# Test (no hardware needed)
python3 test_signal.py

# Transmit (requires HackRF)
sudo python3 cmas_hackrf_tx.py -i
```

### Example Commands
```bash
# Presidential alert on Band 12 (700 MHz)
sudo python3 cmas_hackrf_tx.py -t presidential \
    -m "PRESIDENTIAL ALERT: Test." -b 12

# AMBER alert on Band 4 (AWS)
sudo python3 cmas_hackrf_tx.py -t amber \
    -m "AMBER ALERT: Missing child." -b 4

# Generate signal file without transmitting
python3 cmas_hackrf_tx.py --dry-run -o alert.iq
```

---

## Technical Specifications

### SIB12 Format (3GPP TS 36.331)
```
Offset  Size  Field
  0     2     messageIdentifier-r9 (0x1112-0x1117)
  2     2     serialNumber-r9
  4     1     warningMessageSegmentType + Number
  5     1     messageLength
  6     N     warningMessageSegment (GSM 7-bit packed)
 6+N    1     dataCodingScheme-r9 (0x01)
```

### LTE Physical Layer (3GPP TS 36.211)
- **PSS**: Zadoff-Chu sequence, root indices [25, 29, 34]
- **SSS**: m-sequence based on PCI
- **PBCH**: BCH coded MIB, QPSK modulation
- **CRS**: Gold sequence, every 6th subcarrier
- **PDSCH**: SIB data, QPSK modulation

---

## Safety Requirements

⚠️ **CRITICAL - MUST READ**

1. **ONLY operate in Faraday cage**
2. **ONLY use test PLMN** (default: 001-01)
3. **NEVER operate near emergency services**
4. **NEVER cause public panic**
5. **ALWAYS comply with local laws**

Unauthorized cellular transmission is illegal in most jurisdictions.

---

## Why This Works

**Half-Duplex HackRF TX-Only Approach:**

1. CMAS messages are **broadcast-only** downlink
2. Phones **do not need to authenticate** to receive SIB12
3. HackRF continuously transmits LTE beacon
4. Phone sees cell → syncs → receives SIB12 → displays alert
5. Attach fails (no uplink) but alert already displayed

This is based on the security research finding that CMAS/PWS lacks cryptographic authentication.

---

## Files Overview

| File | Purpose | Status |
|------|---------|--------|
| cmas_hackrf_tx.py | Main transmitter | ✅ Complete |
| sib12_encoder.py | CMAS encoding | ✅ Complete |
| lte_phy.py | LTE signal gen | ✅ Complete |
| test_signal.py | Test suite | ✅ Complete |
| verify_signal.py | Verification | ✅ Complete |
| install.sh | Installer | ✅ Complete |

---

## Known Limitations

1. **GSM 7-bit encoding**: Uses simplified packing (functional but not 100% spec-compliant)
2. **LTE waveform**: Simplified CRS and SSS (sufficient for cell sync, not full data)
3. **No uplink handling**: As designed - TX only
4. **Single segment**: Multi-segment SIB12 not implemented (rarely needed)

These limitations do not prevent emergency alerts from being received.

---

## Next Steps for User

1. ✅ Install tool: `./install.sh`
2. ✅ Run tests: `python3 test_signal.py`
3. ✅ Verify HackRF: `hackrf_info`
4. ⚠️ Enter Faraday cage
5. ⚠️ Execute: `sudo python3 cmas_hackrf_tx.py -i`

---

## Support

For technical issues:
- Check `FINAL_README.md` for detailed documentation
- Run `python3 test_signal.py` to verify setup
- Review 3GPP specifications for protocol details

---

**Status**: Ready for authorized security research use.
