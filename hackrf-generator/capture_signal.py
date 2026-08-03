#!/usr/bin/env python3
"""
CMAS Signal Capture Tool
Captures ZMQ I/Q output from srsENB to a binary file for standalone transmission.

Usage:
    1. Start capture: python3 capture_signal.py -o cmas_signal.bin -d 3
    2. In another terminal: start srsENB with ZMQ output
    3. Capture completes automatically after specified duration
    
Recipient can then transmit with:
    hackrf_transfer -t cmas_signal.bin -f 1952000000 -s 11520000 -x 47 -a 1 -R
"""

import zmq
import sys
import signal
import struct
import time
import argparse

def signal_handler(sig, frame):
    print("\n[!] Capture interrupted")
    sys.exit(0)

signal.signal(signal.SIGINT, signal_handler)

def capture_signal(output_file, duration_sec, zmq_port=2000):
    """
    Capture ZMQ I/Q samples and save to binary file.
    
    Args:
        output_file: Path to output .bin file
        duration_sec: Capture duration in seconds
        zmq_port: ZMQ port to connect to (default: 2000)
    """
    context = zmq.Context()
    socket = context.socket(zmq.REQ)
    socket.connect(f"tcp://127.0.0.1:{zmq_port}")
    socket.setsockopt(zmq.RCVTIMEO, 5000)  # 5 second timeout
    
    print(f"[*] Connecting to ZMQ port {zmq_port}...")
    print(f"[*] Will capture for {duration_sec} seconds")
    print(f"[*] Expected file size: ~{duration_sec * 11.52 * 2:.1f} MB")
    print("[*] Waiting for srsENB to start...")
    
    # Open output file
    f = open(output_file, 'wb')
    
    start_time = None
    samples_received = 0
    bytes_written = 0
    
    try:
        while True:
            # REQ pattern: send dummy request, receive samples
            try:
                socket.send(b'REQ')
                data = socket.recv()
            except zmq.Again:
                if start_time is None:
                    continue  # Still waiting for srsENB
                else:
                    print("[!] ZMQ timeout, capture may be incomplete")
                    break
            
            # Convert complex64 (8 bytes per sample) to int8 I/Q (2 bytes per sample)
            num_complex = len(data) // 8
            fmt = '<' + 'ff' * num_complex
            try:
                floats = struct.unpack(fmt, data[:num_complex*8])
            except struct.error:
                continue
            
            # Convert to int8 (interleaved I/Q)
            int8_data = bytearray()
            for i in range(0, len(floats), 2):
                i_val = max(-128, min(127, int(floats[i] * 127)))
                q_val = max(-128, min(127, int(floats[i+1] * 127)))
                int8_data.append(i_val & 0xFF)
                int8_data.append(q_val & 0xFF)
            
            f.write(int8_data)
            
            samples_received += num_complex
            bytes_written += len(int8_data)
            
            # Start timer on first sample
            if start_time is None:
                start_time = time.time()
                print(f"[+] Capture started! Saving to {output_file}")
            
            elapsed = time.time() - start_time
            
            # Progress update every 0.5 seconds
            if int(elapsed * 2) > int((elapsed - 0.1) * 2):
                mb_written = bytes_written / (1024*1024)
                print(f"\r[+] Captured: {elapsed:.1f}s | {samples_received/1e6:.2f}M samples | {mb_written:.1f} MB", end='', flush=True)
            
            # Check if done
            if elapsed >= duration_sec:
                print()
                break
                
    except KeyboardInterrupt:
        print("\n[!] Capture interrupted by user")
    finally:
        f.close()
        socket.close()
        context.term()
    
    # Summary
    final_mb = bytes_written / (1024*1024)
    actual_duration = time.time() - start_time if start_time else 0
    print(f"\n[+] Capture complete!")
    print(f"    Duration: {actual_duration:.1f} seconds")
    print(f"    Samples: {samples_received:,}")
    print(f"    File: {output_file} ({final_mb:.1f} MB)")
    print()
    print("Recipient can transmit with:")
    print(f"    hackrf_transfer -t {output_file} -f 1952000000 -s 11520000 -x 47 -a 1 -R")
    print()
    print("Change frequency (-f) as needed:")
    print("    Band 2 (1900MHz): -f 1952000000")
    print("    Band 4 (AWS):     -f 2110000000")
    print("    Band 12 (700MHz): -f 729000000")

if __name__ == "__main__":
    parser = argparse.ArgumentParser(
        description='Capture CMAS signal from srsENB ZMQ output to binary file',
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog='''
Examples:
    # Capture 2 seconds (recommended for CMAS)
    python3 capture_signal.py -o alert.bin -d 2
    
    # Capture 5 seconds with verbose progress
    python3 capture_signal.py -o alert.bin -d 5
    
    # Use different ZMQ port
    python3 capture_signal.py -o alert.bin -d 3 -p 3000
        '''
    )
    parser.add_argument('-o', '--output', default='cmas_signal.bin',
                       help='Output binary file (default: cmas_signal.bin)')
    parser.add_argument('-d', '--duration', type=float, default=2.0,
                       help='Capture duration in seconds (default: 2)')
    parser.add_argument('-p', '--port', type=int, default=2000,
                       help='ZMQ port to connect to (default: 2000)')
    
    args = parser.parse_args()
    
    capture_signal(args.output, args.duration, args.port)
