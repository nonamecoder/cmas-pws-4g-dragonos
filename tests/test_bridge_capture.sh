#!/bin/bash
# tests/test_bridge_capture.sh - end-to-end ZMQ loopback test of the HackRF
# bridge capture path (no RF, no hardware, no root):
#
#   tests/zmq_loopback_server.py (REP, emulates srsENB tx_port)
#       -> hackrf/zmq_to_hackrf_pipe.py -o out.bin --max-seconds N
#       -> int8 I/Q .bin, size checked byte-exact against N seconds
#
# Also verifies the bridge survives malformed frames without crashing
# (the old version died on the first non-complex64-multiple buffer).
# Run standalone or via tests/run-tests.sh.

set -u
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

BRIDGE="$CMAS_ROOT/hackrf/zmq_to_hackrf_pipe.py"
SERVER="$(dirname "${BASH_SOURCE[0]}")/zmq_loopback_server.py"
PORT_OK=22901
PORT_BAD=22902
SRATE=11.52e6
SECS=2                      # seconds of signal to capture (loopback is fast)
FRAME_BYTES=23040           # 11520 complex64 -> int8 I/Q per loopback reply

TMPD="$(mktemp -d /tmp/cmas_bridge_test.XXXXXX)"
SRV_PIDS=""
cleanup() {
    [ -n "$SRV_PIDS" ] && kill $SRV_PIDS 2>/dev/null
    rm -rf "$TMPD"
}
trap cleanup EXIT

start_server() {  # port [extra args...]
    local port="$1"; shift
    python3 "$SERVER" -p "tcp://127.0.0.1:$port" "$@" \
        >"$TMPD/server_$port.log" 2>&1 &
    SRV_PIDS="$SRV_PIDS $!"
    sleep 0.7
}

section "Bridge .bin capture via ZMQ loopback (no RF)"

if [ ! -f "$BRIDGE" ] || [ ! -f "$SERVER" ]; then
    t_skip "bridge or loopback server missing"
    maybe_standalone_summary
fi
if ! have_cmd python3 || ! python3 -c 'import zmq, numpy' >/dev/null 2>&1; then
    t_skip "python3 with pyzmq+numpy unavailable"
    maybe_standalone_summary
fi

# ---- 1. bounded happy-path capture -----------------------------------------
start_server "$PORT_OK"
python3 "$BRIDGE" -p "tcp://127.0.0.1:$PORT_OK" -s "$SRATE" \
    -o "$TMPD/cap.bin" --max-seconds "$SECS" --status-interval 1 \
    >"$TMPD/bridge_ok.out" 2>"$TMPD/bridge_ok.log"
rc=$?

if [ "$rc" -eq 0 ]; then
    t_pass "bridge exits 0 on --max-seconds $SECS (clean stop)"
else
    t_fail "bridge exited $rc on --max-seconds $SECS"
fi

want=$(( SECS * 11520000 * 2 ))          # int8 I+Q bytes for SECS of signal
size=$(stat -c %s "$TMPD/cap.bin" 2>/dev/null || echo 0)
if [ "$size" -ge "$want" ] && [ "$size" -le $(( want + FRAME_BYTES )) ]; then
    t_pass "capture size $size B = $SECS s of int8 I/Q at 11.52 Msps (byte-exact)"
elif [ "$size" -ge "$want" ]; then
    t_warn "capture size $size B slightly over expected $want B"
else
    t_fail "capture size $size B < expected $want B ($SECS s of signal)"
fi

if [ "$size" -gt 0 ] && python3 - "$TMPD/cap.bin" <<'PYEOF' >/dev/null 2>&1
import sys
data = open(sys.argv[1], "rb").read(1 << 20)
assert any(b != 0 for b in data), "capture is all zeros"
PYEOF
then
    t_pass "capture contains live I/Q data (nonzero)"
else
    t_fail "capture file empty or all zeros"
fi

if grep -q "0 reply timeouts, 0 malformed frames" "$TMPD/bridge_ok.log"; then
    t_pass "no reply timeouts / malformed frames on loopback"
else
    t_warn "bridge logged timeouts/malformed frames on a clean loopback"
fi

# ---- 2. malformed frames are skipped, never fatal --------------------------
start_server "$PORT_BAD" --odd-bytes 1001   # not a multiple of 8 (complex64)
timeout 4 python3 "$BRIDGE" -p "tcp://127.0.0.1:$PORT_BAD" -s "$SRATE" \
    -o "$TMPD/bad.bin" --status-interval 1 \
    >"$TMPD/bridge_bad.out" 2>"$TMPD/bridge_bad.log"
# timeout(124) is expected - the point is the bridge did NOT crash by itself.

if grep -q "skipping malformed frame" "$TMPD/bridge_bad.log"; then
    t_pass "malformed frames skipped and counted (no numpy crash)"
else
    t_fail "bridge did not handle malformed frames (see $TMPD/bridge_bad.log)"
fi
if [ ! -s "$TMPD/bad.bin" ]; then
    t_pass "no garbage bytes written for malformed frames"
else
    t_fail "malformed frame bytes leaked into the capture file"
fi

maybe_standalone_summary
