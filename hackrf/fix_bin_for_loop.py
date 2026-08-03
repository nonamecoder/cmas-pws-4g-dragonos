#!/usr/bin/env python3
"""
Post-process a captured HackRF .bin file for seamless looped replay.

The ZMQ->int8 bridge starts capturing as soon as srsENB's ZMQ RF port is
reachable, which usually produces a short burst of leading zero samples before
the cell is fully on air.  When the file is replayed with hackrf_transfer -R,
those leading zeros become a silence gap at every loop boundary.  This script
removes leading/trailing silence and aligns the file to whole LTE radio frames
(10 ms @ 11.52 Msps == 115200 complex samples) so the loop boundary is clean.

Optionally it can tile the trimmed segment N times to make a longer file,
which both reduces how often the loop boundary occurs and makes the file
look more like a continuous transmission to a camping UE.

Usage:
    fix_bin_for_loop.py input.bin output.bin [--sample-rate 11520000]
        [--frame-ms 10.0] [--copies 4]
"""

import argparse
import os
import sys


def log(msg: str) -> None:
    sys.stderr.write(msg if msg.endswith("\n") else msg + "\n")
    sys.stderr.flush()


def find_leading_silence(path: str, pair_size: int = 2,
                         silence_threshold: int = 0) -> int:
    """Return number of leading zero I/Q pairs (each pair = 2 bytes)."""
    count = 0
    chunk = 2 * 1024 * 1024  # 2 MB chunks
    with open(path, "rb") as f:
        while True:
            data = f.read(chunk)
            if not data:
                break
            # data length is even; iterate by bytes
            for i in range(0, len(data), pair_size):
                if data[i] == 0 and data[i + 1] == 0:
                    count += 1
                else:
                    return count
    return count


def find_trailing_silence(path: str, pair_size: int = 2,
                          silence_threshold: int = 0) -> int:
    """Return number of trailing zero I/Q pairs."""
    count = 0
    chunk = 2 * 1024 * 1024
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        pos = size
        while pos > 0:
            read_size = min(chunk, pos)
            pos -= read_size
            f.seek(pos)
            data = f.read(read_size)
            local = 0
            for i in range(len(data) - pair_size, -1, -pair_size):
                if data[i] == 0 and data[i + 1] == 0:
                    local += 1
                else:
                    return count + local
            count += local
    return count


def copy_segment(src: str, dst: str, start_byte: int, length_bytes: int,
                 copies: int = 1) -> None:
    """Copy [start_byte, start_byte+length_bytes) from src to dst, copies times."""
    chunk = 4 * 1024 * 1024
    with open(src, "rb") as f_in, open(dst, "wb") as f_out:
        f_in.seek(start_byte)
        remaining = length_bytes
        buf_cache = []
        # first pass: read, cache if we need to copy more than once
        while remaining > 0:
            to_read = min(chunk, remaining)
            buf = f_in.read(to_read)
            if not buf:
                raise IOError("Unexpected EOF reading source file")
            if copies == 1:
                f_out.write(buf)
            else:
                buf_cache.append(buf)
                f_out.write(buf)
            remaining -= len(buf)
        # subsequent passes: write cached buffers
        for _ in range(1, copies):
            for buf in buf_cache:
                f_out.write(buf)


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Trim silence and align a HackRF .bin for looped replay.")
    parser.add_argument("input", help="Input int8 I/Q .bin file")
    parser.add_argument("output", help="Output int8 I/Q .bin file")
    parser.add_argument("-s", "--sample-rate", type=float, default=11.52e6,
                        help="Sample rate in Hz (default 11.52e6)")
    parser.add_argument("--frame-ms", type=float, default=10.0,
                        help="Radio frame duration in ms (default 10.0)")
    parser.add_argument("-c", "--copies", type=int, default=1,
                        help="Tile the trimmed segment this many times "
                             "(default 1, e.g. 4 -> ~120 s from ~30 s)")
    parser.add_argument("--keep-temp", action="store_true",
                        help="Do not remove the intermediate trimmed file")
    args = parser.parse_args()

    if args.copies < 1:
        log("error: --copies must be >= 1")
        return 2

    if not os.path.isfile(args.input):
        log("error: input file not found: %s" % args.input)
        return 2

    input_size = os.path.getsize(args.input)
    if input_size % 2:
        log("warning: input file has odd byte count; trailing byte will be ignored")
        input_size -= 1

    samples = input_size // 2
    frame_samples = int(args.sample_rate * args.frame_ms / 1000.0)
    if frame_samples <= 0:
        log("error: computed frame_samples is zero")
        return 2

    log("[fix-bin] input:  %s (%d bytes, %.3f s)"
        % (args.input, input_size, samples / args.sample_rate))
    log("[fix-bin] sample-rate %.3f MHz, frame %.1f ms -> %d samples/frame"
        % (args.sample_rate / 1e6, args.frame_ms, frame_samples))

    leading_pairs = find_leading_silence(args.input)
    trailing_pairs = find_trailing_silence(args.input)
    log("[fix-bin] leading silence:  %d samples (%.3f ms)"
        % (leading_pairs, leading_pairs / args.sample_rate * 1000))
    log("[fix-bin] trailing silence: %d samples (%.3f ms)"
        % (trailing_pairs, trailing_pairs / args.sample_rate * 1000))

    # Align start to the next whole radio frame boundary.
    start_sample = ((leading_pairs + frame_samples - 1) // frame_samples) * frame_samples
    if start_sample >= samples - trailing_pairs:
        log("error: file is all silence after alignment")
        return 1

    # Align end to the previous whole radio frame boundary.
    end_sample = ((samples - trailing_pairs) // frame_samples) * frame_samples

    start_byte = start_sample * 2
    length_samples = end_sample - start_sample
    length_bytes = length_samples * 2

    log("[fix-bin] trimming to frames %d..%d (%d frames, %.3f s)"
        % (start_sample // frame_samples, end_sample // frame_samples - 1,
           length_samples // frame_samples, length_samples / args.sample_rate))

    if args.copies > 1:
        log("[fix-bin] tiling %d copies -> %.3f s total"
            % (args.copies, length_samples * args.copies / args.sample_rate))

    try:
        copy_segment(args.input, args.output, start_byte, length_bytes,
                     copies=args.copies)
    except OSError as exc:
        log("error: failed to write output: %s" % exc)
        return 1

    out_size = os.path.getsize(args.output)
    log("[fix-bin] wrote %s (%d bytes, %.3f s)"
        % (args.output, out_size, out_size / 2 / args.sample_rate))
    return 0


if __name__ == "__main__":
    sys.exit(main())
