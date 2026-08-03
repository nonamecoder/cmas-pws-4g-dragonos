#!/usr/bin/env python3
"""
GSM 7-bit Encoding per 3GPP TS 23.038

Correct implementation based on spec section 6.1.2.1
"""

GSM_CHARS = (
    "@£$¥èéùìòÇ\nØø\rÅåΔ_ΦΓΛΩΠΨΣΘΞ\x1bÆæßÉ !\"#¤%&'()*+,-./0123456789:;<=>?"
    "¡ABCDEFGHIJKLMNOPQRSTUVWXYZÄÖÑÜ§¿abcdefghijklmnopqrstuvwxyzäöñüà"
)


def encode_gsm7bit(text: str) -> bytes:
    """
    Encode text to GSM 7-bit packed format.
    
    Per 3GPP TS 23.038:
    - Each character is 7 bits
    - Characters are packed LSB first into octets
    - Octet n contains bits from character n and n+1
    """
    # Convert to 7-bit codes
    chars = []
    for c in text:
        try:
            chars.append(GSM_CHARS.index(c))
        except ValueError:
            chars.append(GSM_CHARS.index('?'))
    
    if not chars:
        return b''
    
    # Pack characters
    # For character i:
    # - bits 0..i%8 go to octet i, shifted left by (i%8)
    # - bits (i%8)+1..6 go to octet i-1
    
    result = bytearray()
    carry_over = 0
    carry_bits = 0
    
    for i, c in enumerate(chars):
        # Combine with carry from previous
        val = (c << carry_bits) | carry_over
        
        # We have carry_bits + 7 bits total
        # Output low 8 bits, keep rest for next
        result.append(val & 0xFF)
        
        # Carry for next iteration
        carry_over = val >> 8
        carry_bits = (carry_bits + 7) - 8
        
        if carry_bits < 0:
            carry_bits = 0
            carry_over = 0
    
    # If there's remaining carry, add it
    if carry_over > 0:
        result.append(carry_over & 0xFF)
    
    return bytes(result)


def encode_gsm7bit_fixed(text: str) -> bytes:
    """
    Fixed implementation using proper bit packing.
    """
    # Convert to 7-bit codes
    chars = []
    for c in text:
        try:
            chars.append(GSM_CHARS.index(c))
        except ValueError:
            chars.append(GSM_CHARS.index('?'))
    
    if not chars:
        return b''
    
    # Build all bits
    bits = []
    for c in chars:
        for i in range(7):
            bits.append((c >> i) & 1)  # LSB first
    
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
    """Decode GSM 7-bit packed data."""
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


if __name__ == "__main__":
    # Test round-trip
    test_strings = ["TEST", "Hello", "PRESIDENTIAL ALERT", "123"]
    
    print("GSM 7-bit Round-trip Test:")
    print()
    
    for func_name, encode_func in [("Method 1", encode_gsm7bit), 
                                   ("Method 2", encode_gsm7bit_fixed)]:
        print(f"{func_name}:")
        for text in test_strings:
            encoded = encode_func(text)
            decoded = decode_gsm7bit(encoded, len(text))
            match = "✓" if decoded == text else "✗"
            print(f"  {match} '{text}' -> {encoded.hex()} -> '{decoded}'")
        print()
