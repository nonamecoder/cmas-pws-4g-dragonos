#!/usr/bin/env python3
"""
ZMQ-to-HackRF Pipe Bridge for srsENB

Receives I/Q samples from srsENB via ZeroMQ and pipes to hackrf_transfer stdin.

Usage:
    # Pipe to hackrf_transfer (recommended)
    sudo python3 zmq_to_hackrf_pipe.py | sudo hackrf_transfer -t - -f 729000000 -s 11520000 -x 47 -a 1
    
    # Then start srsENB with ZMQ output
    sudo srsenb /path/to/enb.conf --rf.device_name=zmq --rf.device_args="tx_port=tcp://127.0.0.1:2000,rx_port=tcp://127.0.0.1:2001,base_srate=11.52e6"

Architecture:
    srsENB (ZMQ REP on tx_port) -> Python REQ socket -> int8 conversion -> stdout -> hackrf_transfer stdin
"""

import sys
import time
import signal
import numpy as np
import zmq

# Configuration
ZMQ_TX_PORT = "tcp://127.0.0.1:2000"
SAMPLE_RATE = 11.52e6

# Track state
running = True
frames_received = 0
samples_converted = 0


def signal_handler(sig, frame):
    global running
    running = False


signal.signal(signal.SIGINT, signal_handler)
signal.signal(signal.SIGTERM, signal_handler)


def float_to_int8(samples: np.ndarray) -> bytes:
    """Convert complex float to interleaved int8 bytes."""
    max_val = np.max(np.abs(samples))
    if max_val > 0:
        scale = 100.0 / max_val
    else:
        scale = 0.0
    
    scaled_real = np.clip(samples.real * scale, -127, 127).astype(np.int8)
    scaled_imag = np.clip(samples.imag * scale, -127, 127).astype(np.int8)
    
    interleaved = np.empty(len(samples) * 2, dtype=np.int8)
    interleaved[0::2] = scaled_real
    interleaved[1::2] = scaled_imag
    
    return interleaved.tobytes()


def create_req_socket(ctx):
    """Create a fresh REQ socket."""
    sock = ctx.socket(zmq.REQ)
    sock.connect(ZMQ_TX_PORT)
    sock.RCVTIMEO = 5000  # 5 second timeout
    return sock


def main():
    global running, frames_received, samples_converted
    
    sys.stderr.write("[ZMQ Bridge] Starting...\n")
    sys.stderr.write(f"[ZMQ Bridge] Connecting to {ZMQ_TX_PORT}\n")
    sys.stderr.flush()
    
    ctx = zmq.Context()
    sock = create_req_socket(ctx)
    
    sys.stderr.write("[ZMQ Bridge] Connected. Waiting for srsENB...\n")
    sys.stderr.flush()
    
    last_status = time.time()
    
    while running:
        try:
            # REQ pattern: send request, then receive samples
            sock.send(b"REQ", zmq.NOBLOCK)
            
            # Wait for response
            if sock.poll(5000):  # 5 second timeout
                data = sock.recv()
                
                # Convert bytes to complex float samples
                samples = np.frombuffer(data, dtype=np.complex64)
                
                if len(samples) > 0:
                    # Convert and write to stdout (pipe to hackrf_transfer)
                    int8_data = float_to_int8(samples)
                    sys.stdout.buffer.write(int8_data)
                    sys.stdout.buffer.flush()
                    
                    frames_received += 1
                    samples_converted += len(samples)
                    
                    # Status update every 5 seconds
                    now = time.time()
                    if now - last_status >= 5.0:
                        sys.stderr.write(
                            f"[ZMQ Bridge] {frames_received} frames, "
                            f"{samples_converted/1e6:.2f}M samples "
                            f"({samples_converted/SAMPLE_RATE:.1f}s of signal)\n"
                        )
                        sys.stderr.flush()
                        last_status = now
            else:
                # Timeout - close and recreate socket to reset state machine
                sys.stderr.write("[ZMQ Bridge] Timeout, waiting for srsENB to start...\n")
                sys.stderr.flush()
                sock.close()
                time.sleep(1.0)
                sock = create_req_socket(ctx)
                    
        except zmq.error.Again:
            # Non-blocking send failed or timeout - recreate socket
            sock.close()
            time.sleep(0.5)
            sock = create_req_socket(ctx)
            continue
            
        except zmq.error.ZMQError as e:
            sys.stderr.write(f"[ZMQ Bridge] ZMQ error: {e}\n")
            sys.stderr.flush()
            sock.close()
            time.sleep(0.5)
            sock = create_req_socket(ctx)
            continue
            
        except BrokenPipeError:
            sys.stderr.write("[ZMQ Bridge] Pipe broken (hackrf_transfer stopped?)\n")
            sys.stderr.flush()
            break
    
    sys.stderr.write(
        f"[ZMQ Bridge] Stopped. Total: {frames_received} frames, "
        f"{samples_converted/1e6:.2f}M samples\n"
    )
    sys.stderr.flush()
    
    sock.close()
    ctx.term()


if __name__ == "__main__":
    main()
