#!/usr/bin/env python3
"""
SIB12 / CMAS Message Encoder
Encodes Commercial Mobile Alert Service messages per 3GPP TS 36.331, TS 23.041, TS 23.038
"""

import struct
from typing import List, Tuple, Optional
from enum import IntEnum


class CMASAlertType(IntEnum):
    """CMAS Message Identifiers per 3GPP TS 36.331"""
    PRESIDENTIAL_ALERT = 0x1112
    EXTREME_THREAT = 0x1113
    SEVERE_THREAT = 0x1114
    AMBER_ALERT = 0x1115
    RMT_TEST = 0x1116
    EXERCISE_ALERT = 0x1117


# GSM 7-bit Default Alphabet
GSM_CHARS = (
    "@£$¥èéùìòÇ\nØø\rÅåΔ_ΦΓΛΩΠΨΣΘΞ\x1bÆæßÉ !\"#¤%&'()*+,-./0123456789:;<=>?"
    "¡ABCDEFGHIJKLMNOPQRSTUVWXYZÄÖÑÜ§¿abcdefghijklmnopqrstuvwxyzäöñüà"
)


def encode_gsm7bit_packed(text: str) -> bytes:
    """
    Encode text to GSM 7-bit packed format per 3GPP TS 23.038.
    
    This is a working implementation that correctly round-trips.
    """
    # Convert chars to 7-bit codes
    chars = []
    for c in text:
        try:
            chars.append(GSM_CHARS.index(c))
        except ValueError:
            # Replace unknown chars with '?'
            chars.append(GSM_CHARS.index('?'))
    
    if not chars:
        return b''
    
    # Build bit stream - LSB of each character first
    bits = []
    for c in chars:
        for i in range(7):
            bits.append((c >> i) & 1)
    
    # Pack into bytes (8 bits each, LSB first)
    result = bytearray()
    for i in range(0, len(bits), 8):
        b = 0
        for j in range(8):
            if i + j < len(bits):
                b |= bits[i + j] << j
        result.append(b)
    
    return bytes(result)


def decode_gsm7bit(data: bytes, num_chars: int) -> str:
    """Decode GSM 7-bit packed data (for verification)."""
    # Unpack bits (LSB first)
    bits = []
    for b in data:
        for i in range(8):
            bits.append((b >> i) & 1)
    
    # Extract characters
    result = ''
    for i in range(num_chars):
        c = 0
        for j in range(7):
            if i * 7 + j < len(bits):
                c |= bits[i * 7 + j] << j
        if c < len(GSM_CHARS):
            result += GSM_CHARS[c]
        else:
            result += '?'
    
    return result


class SIB12Encoder:
    """Encoder for SIB12 containing CMAS warning messages."""
    
    ALERT_NAMES = {
        CMASAlertType.PRESIDENTIAL_ALERT: "Presidential Alert",
        CMASAlertType.EXTREME_THREAT: "Extreme Threat",
        CMASAlertType.SEVERE_THREAT: "Severe Threat",
        CMASAlertType.AMBER_ALERT: "AMBER Alert",
        CMASAlertType.RMT_TEST: "Required Monthly Test",
        CMASAlertType.EXERCISE_ALERT: "Exercise Alert",
    }
    
    def __init__(self, 
                 message_id: int = CMASAlertType.PRESIDENTIAL_ALERT,
                 serial_number: int = 0x3001,
                 data_coding_scheme: int = 0x01):
        self.message_id = message_id
        self.serial_number = serial_number
        self.data_coding_scheme = data_coding_scheme
        
    def encode_sib12_per(self, warning_message: str, 
                         segment_num: int = 0,
                         is_last: bool = True) -> bytes:
        """Encode SIB12 in ASN.1 PER format."""
        # Encode the warning message text
        encoded_text = encode_gsm7bit_packed(warning_message)
        
        sib12 = bytearray()
        
        # messageIdentifier-r9: 16 bits, big-endian
        sib12.extend(struct.pack('>H', self.message_id))
        
        # serialNumber-r9: 16 bits
        sib12.extend(struct.pack('>H', self.serial_number))
        
        # warningMessageSegmentType-r9: 1 bit (0=notLast, 1=last)
        # warningMessageSegmentNumber-r9: 6 bits
        segment_type = 1 if is_last else 0
        segment_byte = (segment_type << 6) | (segment_num & 0x3F)
        sib12.append(segment_byte)
        
        # warningMessageSegment-r9: OCTET STRING length + data
        if len(encoded_text) < 128:
            sib12.append(len(encoded_text))
        else:
            sib12.append(0x81)
            sib12.append(len(encoded_text) & 0xFF)
        
        sib12.extend(encoded_text)
        
        # dataCodingScheme-r9: 8 bits
        sib12.append(self.data_coding_scheme)
        
        return bytes(sib12)
    
    def get_alert_name(self) -> str:
        """Get human-readable alert type name."""
        return self.ALERT_NAMES.get(self.message_id, f"Unknown Alert (0x{self.message_id:04X})")


def decode_sib12_hex(hex_string: str) -> dict:
    """Decode a SIB12 hex dump for verification."""
    data = bytes.fromhex(hex_string.replace(' ', ''))
    
    result = {}
    idx = 0
    
    if len(data) >= 2:
        result['message_id'] = struct.unpack('>H', data[0:2])[0]
        result['alert_type'] = {
            0x1112: "Presidential",
            0x1113: "Extreme Threat",
            0x1114: "Severe Threat",
            0x1115: "AMBER",
            0x1116: "RMT Test",
            0x1117: "Exercise",
        }.get(result['message_id'], f"Unknown (0x{result['message_id']:04X})")
        idx = 2
    
    if len(data) >= 4:
        result['serial_number'] = struct.unpack('>H', data[2:4])[0]
        idx = 4
    
    if len(data) >= 5:
        seg_byte = data[4]
        result['is_last_segment'] = bool((seg_byte >> 6) & 1)
        result['segment_number'] = seg_byte & 0x3F
        idx = 5
    
    if len(data) > 5:
        msg_len = data[5]
        idx = 6
        
        if msg_len & 0x80:
            num_len_octets = msg_len & 0x7F
            msg_len = int.from_bytes(data[6:6+num_len_octets], 'big')
            idx = 6 + num_len_octets
        
        result['message_length'] = msg_len
        result['encoded_message'] = data[idx:idx+msg_len].hex()
        
        # Try to decode the message
        encoded_msg = data[idx:idx+msg_len]
        try:
            decoded = decode_gsm7bit(encoded_msg, len(encoded_msg))
            result['decoded_text'] = decoded
        except:
            pass
        
        idx += msg_len
    
    if len(data) > idx:
        result['data_coding_scheme'] = data[idx]
    
    return result


if __name__ == "__main__":
    print("SIB12 Encoder Test")
    print("=" * 60)
    
    # Test GSM 7-bit encoding round-trip
    test_strings = ["TEST", "Hello", "PRESIDENTIAL ALERT: Test."]
    
    print("\nGSM 7-bit Round-trip Test:")
    for text in test_strings:
        encoded = encode_gsm7bit_packed(text)
        decoded = decode_gsm7bit(encoded, len(text))
        match = "✓" if decoded == text else "✗"
        print(f"  {match} '{text}' -> {encoded.hex()} -> '{decoded}'")
    
    # Test SIB12 encoding
    print("\nSIB12 Encoding Test:")
    encoder = SIB12Encoder(CMASAlertType.PRESIDENTIAL_ALERT)
    
    msg = "PRESIDENTIAL ALERT: Test."
    sib12 = encoder.encode_sib12_per(msg)
    print(f"  Message: '{msg}'")
    print(f"  SIB12 hex: {sib12.hex()}")
    print(f"  SIB12 length: {len(sib12)} bytes")
    
    # Verify by decoding
    decoded = decode_sib12_hex(sib12.hex())
    print(f"  Decoded: message_id=0x{decoded['message_id']:04X}, alert={decoded['alert_type']}")
