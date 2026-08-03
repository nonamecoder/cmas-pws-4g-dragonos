# CMAS-HackRF

**Emergency Alert Broadcast Tool for HackRF One**

A standalone tool for transmitting CMAS (Commercial Mobile Alert Service) / PWS (Public Warning System) emergency alerts using the HackRF One software-defined radio.

> ⚠️ **WARNING: FOR AUTHORIZED SECURITY RESEARCH ONLY**
> 
> This tool broadcasts real cellular signals that can trigger emergency alerts on phones. 
> **Only operate in a properly shielded Faraday cage.**
> Unauthorized cellular transmission is **ILLEGAL** and a federal crime in most jurisdictions.

## Overview

CMAS-HackRF generates LTE downlink broadcast signals containing SIB12 (System Information Block 12) messages with CMAS emergency alerts. It implements:

- **PSS/SSS**: Primary and Secondary Synchronization Signals
- **PBCH**: Physical Broadcast Channel with MIB
- **CRS**: Cell Reference Signals
- **PDSCH**: Physical Downlink Shared Channel with SIB1, SIB2, and SIB12
- **GSM 7-bit packing**: Per 3GPP TS 23.038 for warning messages

### Why This Works with Half-Duplex HackRF

CMAS messages are **broadcast-only downlink signals**. Phones receive and display alerts even without completing authentication with the cell tower. The HackRF only needs to transmit - it doesn't need to receive the phone's uplink responses.

When a phone sees the broadcast:
1. It synchronizes to the PSS/SSS
2. Decodes MIB on PBCH
3. Decodes SIB1 to find SIB12 scheduling
4. Receives SIB12 with the CMAS message
5. **Displays the alert immediately** - even if authentication fails

## Features

- **All CMAS Alert Types**:
  - Presidential Alert (0x1112) - Cannot be disabled
  - Extreme Threat (0x1113)
  - Severe Threat (0x1114)
  - AMBER Alert (0x1115)
  - Required Monthly Test (0x1116)
  - Exercise Alert (0x1117)

- **Multi-Band Support**: Bands 2, 4, 12 (easily extensible)
- **Configurable Cell Parameters**: PCI, PLMN, bandwidth
- **Interactive and CLI Modes**
- **I/Q Recording**: Save signals for replay

## Installation

### Prerequisites

- Python 3.8+
- HackRF One with firmware >= 2023.01.1
- Linux (Ubuntu 20.04+ recommended)

### Install Dependencies

```bash
# Install system dependencies
sudo apt-get update
sudo apt-get install -y python3-pip python3-numpy python3-scipy

# Install HackRF host tools
sudo apt-get install -y hackrf libhackrf-dev

# Install Python dependencies
pip3 install -r requirements.txt

# Install python-hackrf (if not available via pip)
git clone https://github.com/greatscottgadgets/hackrf.git
cd hackrf/host/python
pip3 install .
```

### Verify HackRF Connection

```bash
hackrf_info
```

You should see your device information.

## Usage

### Quick Start - Interactive Mode

```bash
sudo python3 cmas_hackrf.py -i
```

This launches an interactive menu for selecting alert type, message, and band.

### Command Line Examples

**Presidential Alert (Band 12 - 700 MHz)**:
```bash
sudo python3 cmas_hackrf.py --type presidential \
    --message "PRESIDENTIAL ALERT: Test message."
```

**AMBER Alert on Band 4 (AWS)**:
```bash
sudo python3 cmas_hackrf.py --type amber --band 4 --earfcn 1950 \
    --message "AMBER ALERT: Missing child in your area."
```

**Custom PCI and Higher Gain**:
```bash
sudo python3 cmas_hackrf.py --pci 42 --gain 47 \
    --message "SEVERE ALERT: Weather warning."
```

**Generate Signal Without Transmitting**:
```bash
python3 cmas_hackrf.py --dry-run --output alert.iq \
    --message "TEST ALERT" --duration 10
```

**Transmit Saved I/Q File**:
```bash
hackrf_transfer -t alert.iq -f 729000000 -s 7680000 -a 1 -x 47
```

### All Command Options

```
Alert Options:
  -t, --type {presidential,extreme,severe,amber,test,exercise}
                        CMAS alert type (default: presidential)
  -m, --message         Alert message text (max 93 chars)

RF Parameters:
  -b, --band {2,4,12}   LTE band (default: 12)
  -e, --earfcn          Downlink EARFCN
  --pci                 Physical Cell ID 0-503 (default: 1)
  --mcc                 Mobile Country Code (default: 404)
  --mnc                 Mobile Network Code (default: 20)
  --n-rb {6,15,25,50,75,100}
                        Number of resource blocks (default: 25 = 5 MHz)
  -g, --gain            TX gain 0-47 dB (default: 47)
  --no-amp              Disable RF amplifier
  --sample-rate         Sample rate in Hz (default: 7.68 MHz)

Transmission:
  -d, --duration        Transmission duration in seconds (default: 60)
  --one-shot            Transmit once instead of looping
  -o, --output          Save I/Q samples to file
  --dry-run             Generate signal without transmitting

Mode:
  -i, --interactive     Run in interactive mode
  --no-banner           Skip banner display
```

## Technical Details

### SIB12 Structure (3GPP TS 36.331)

```
SystemInformationBlockType12 ::= SEQUENCE {
    messageIdentifier-r9    INTEGER (0..65535),
    serialNumber-r9         INTEGER (0..65535),
    warningMessageSegmentType-r9    ENUMERATED {notLastSegment, lastSegment},
    warningMessageSegmentNumber-r9  INTEGER (0..63),
    warningMessageSegment-r9        OCTET STRING,
    dataCodingScheme-r9             INTEGER (0..255) OPTIONAL,
    ...
}
```

### CMAS Message Identifiers

| Hex Value | Alert Type | User Disable? |
|-----------|-----------|---------------|
| 0x1112 | Presidential | ❌ NO |
| 0x1113 | Extreme Threat | ✅ Yes |
| 0x1114 | Severe Threat | ✅ Yes |
| 0x1115 | AMBER Alert | ✅ Yes |
| 0x1116 | RMT Test | ✅ Yes |
| 0x1117 | Exercise | ✅ Yes |

### GSM 7-bit Packing (3GPP TS 23.038)

Warning messages are encoded using GSM 7-bit packed format:
- 7 bits per character
- Characters packed into 8-bit octets
- 160 characters max per segment (93 for single-segment SIB12)

### LTE Signal Structure

The generated signal includes:

1. **Subframe 0 (10 ms)**: PSS, SSS, PBCH (MIB), SIB1
2. **Subframe 5 (10 ms)**: PSS, SSS, SIB2
3. **Subframe 6 (10 ms)**: SIB12 (CMAS) on PDSCH

Each radio frame is 10 ms. The signal loops continuously for the specified duration.

## Architecture

```
cmas_hackrf.py        # Main CLI interface
├── sib12_encoder.py  # CMAS message encoding (GSM 7-bit, ASN.1)
├── lte_generator.py  # LTE physical layer generator
│   ├── PSS/SSS generator
│   ├── PBCH generator (MIB)
│   ├── CRS generator
│   └── PDSCH generator (SIB1/SIB2/SIB12)
└── hackrf_tx.py      # HackRF interface
```

## Comparison to srsENB+USRP

| Feature | srsENB+USRP B210 | CMAS-HackRF |
|---------|------------------|-------------|
| Hardware Cost | ~$1200 | ~$300 |
| Duplex | Full-duplex | Half-duplex |
| Works for CMAS | ✅ Yes | ✅ Yes |
| Data Bearer | ✅ Yes | ❌ No (TX only) |
| Complexity | Full LTE stack | Broadcast only |
| Portability | Desktop | Laptop/Raspberry Pi |

## Troubleshooting

### "Could not open HackRF device"
- Check USB connection: `lsusb | grep HackRF`
- Check permissions: `sudo usermod -aG plugdev $USER` then logout/login
- Try with sudo: `sudo python3 cmas_hackrf.py ...`

### "Device not found" in WSL
- Use `usbipd` to forward USB device to WSL
- See: https://docs.microsoft.com/en-us/windows/wsl/connect-usb

### Signal not received by phone
- Verify frequency/band matches target phone's capabilities
- Ensure sufficient TX gain (try maximum 47 dB)
- Check antenna connection
- Verify phone has emergency alerts enabled in settings

### Phone sees network but no alert
- Message may be too long (max 93 chars for single segment)
- Try toggling airplane mode on phone
- Restart phone (clears SIB cache)

## Legal and Ethical Use

This tool is intended for:
- ✅ Authorized security research
- ✅ Educational demonstrations
- ✅ Vulnerability disclosure
- ✅ Testing in licensed RF test facilities

**NOT for:**
- ❌ Unauthorized broadcasting
- ❌ Causing public panic
- ❌ Criminal activity
- ❌ Interference with emergency services

## References

- 3GPP TS 36.331: LTE RRC Protocol Specification
- 3GPP TS 36.211: Physical Channels and Modulation
- 3GPP TS 23.041: Technical Realization of CBS
- 3GPP TS 23.038: Alphabet and Language-Specific Information
- University of Colorado Boulder: "This is Your President Speaking" (MobiSys 2019)

## License

AGPL v3 - See LICENSE file

## Disclaimer

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND. THE AUTHORS
ARE NOT RESPONSIBLE FOR ANY ILLEGAL USE OF THIS TOOL. USERS ARE SOLELY
RESPONSIBLE FOR ENSURING COMPLIANCE WITH ALL APPLICABLE LAWS.
