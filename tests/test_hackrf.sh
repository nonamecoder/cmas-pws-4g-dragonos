#!/bin/bash
# tests/test_hackrf.sh - verify the HackRF/ZMQ path contract: bridge present,
# enb_hackrf.conf uses the zmq device with the agreed tx_port and base_srate,
# and (informationally) the HackRF tooling is available.
# Run standalone or via tests/run-tests.sh.

set -u
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

BRIDGE="$CMAS_ROOT/hackrf/zmq_to_hackrf_pipe.py"
TX_SH="$CMAS_ROOT/hackrf/hackrf_tx.sh"
ENB_HACKRF="$CFG_DIR/enb_hackrf.conf"

section "HackRF bridge files"
if [ -f "$BRIDGE" ]; then
    assert_file "$BRIDGE" "ZMQ->HackRF bridge"
    # Bridge defaults should match the spec.
    grep -q "$EXP_ZMQ_TXPORT" "$BRIDGE" \
        && t_pass "bridge default tx_port = $EXP_ZMQ_TXPORT" \
        || t_warn "bridge default tx_port != $EXP_ZMQ_TXPORT"
    grep -q "$EXP_SRATE" "$BRIDGE" \
        && t_pass "bridge default sample-rate = $EXP_SRATE" \
        || t_warn "bridge default sample-rate != $EXP_SRATE"
else
    t_warn "hackrf/zmq_to_hackrf_pipe.py not present yet"
fi
[ -f "$TX_SH" ] && assert_exe "$TX_SH" "hackrf_tx.sh" \
    || t_warn "hackrf/hackrf_tx.sh not present yet"

section "enb_hackrf.conf ZMQ contract"
if [ ! -f "$ENB_HACKRF" ]; then
    t_warn "config/enb_hackrf.conf not present yet"
else
    # device_name = zmq
    dn="$(cfg_value "$ENB_HACKRF" device_name)"
    if [ "$dn" = "zmq" ]; then t_pass "device_name = zmq"
    else t_fail "device_name = '${dn:-<none>}' (expected zmq for the HackRF path)"; fi

    # device_args must carry the tx_port and base_srate
    if grep -E '^[[:space:]]*device_args' "$ENB_HACKRF" | grep "tx_port=.*:${EXP_ZMQ_PORT}" >/dev/null 2>&1; then
        t_pass "device_args tx_port on port $EXP_ZMQ_PORT"
    else
        t_fail "device_args missing tx_port=...:$EXP_ZMQ_PORT"
    fi
    if grep -E '^[[:space:]]*device_args' "$ENB_HACKRF" | grep "base_srate=${EXP_SRATE}" >/dev/null 2>&1; then
        t_pass "device_args base_srate = $EXP_SRATE"
    else
        t_warn "device_args base_srate != $EXP_SRATE (must equal hackrf_transfer -s)"
    fi
fi

section "HackRF tooling (informational)"
have_cmd hackrf_transfer && t_pass "hackrf_transfer found" \
    || t_warn "hackrf_transfer not in PATH (needed to transmit)"
have_cmd hackrf_info && t_pass "hackrf_info found" \
    || t_warn "hackrf_info not in PATH"
if have_cmd python3; then
    if python3 -c 'import zmq, numpy' >/dev/null 2>&1; then
        t_pass "python3 has pyzmq + numpy"
    else
        t_warn "python3 missing pyzmq/numpy (pip3 install -r hackrf/requirements.txt)"
    fi
else
    t_warn "python3 not found (bridge needs it)"
fi

section "ZMQ->HackRF bridge data path (int8 conversion)"
# Unit-test the capture path the bridge applies to every ZMQ frame:
# complex64 -> interleaved int8 I/Q for hackrf_transfer stdin.
if [ -f "$BRIDGE" ] && have_cmd python3 && python3 -c 'import zmq, numpy' >/dev/null 2>&1; then
    if python3 - "$BRIDGE" <<'PYEOF' >/dev/null 2>&1
import sys, importlib.util
sys.dont_write_bytecode = True  # keep the source tree free of __pycache__
import numpy as np
spec = importlib.util.spec_from_file_location("bridge", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
# fixed scale: exact interleaved I,Q bytes (signed int8)
out = mod.float_to_int8(np.array([1+2j, 3+4j], dtype=np.complex64), 100, 1.0)
assert list(np.frombuffer(out, dtype=np.int8)) == [1, 2, 3, 4]
# fixed scale clips to the int8 range
out = mod.float_to_int8(np.array([1-1j], dtype=np.complex64), 100, 200.0)
assert list(np.frombuffer(out, dtype=np.int8)) == [127, -127]
# auto peak: a pure-real peak-magnitude sample lands exactly on the peak
out = mod.float_to_int8(np.array([0.5+0.25j, 1+0j], dtype=np.complex64), 100, 0.0)
assert list(np.frombuffer(out, dtype=np.int8)) == [50, 25, 100, 0]
# empty input -> empty output
assert mod.float_to_int8(np.array([], dtype=np.complex64), 100, 0.0) == b""
PYEOF
    then
        t_pass "bridge float_to_int8: interleave, clip, auto-peak, empty input"
    else
        t_fail "bridge float_to_int8 conversion incorrect ($BRIDGE)"
    fi
else
    t_skip "bridge int8 unit test (bridge or python deps unavailable)"
fi

section "HackRF capture mode (ZMQ loopback, no RF)"
# End-to-end capture: a throwaway ZMQ REP server (what the eNB tx_port is)
# answers every request with a complex64 frame; the bridge runs with
# -o FILE --max-seconds and must write whole frames of int8 I/Q.
if [ -f "$BRIDGE" ] && have_cmd python3 && python3 -c 'import zmq, numpy' >/dev/null 2>&1; then
    TMPBIN="$(mktemp --suffix=.bin)"
    if python3 - "$BRIDGE" "$TMPBIN" <<'PYEOF' >/dev/null 2>&1
import sys, subprocess, threading
sys.dont_write_bytecode = True
import numpy as np, zmq
bridge, out = sys.argv[1], sys.argv[2]
ctx = zmq.Context()
rep = ctx.socket(zmq.REP)
port = rep.bind_to_random_port("tcp://127.0.0.1")
frame_len = 4096
frame = (np.random.randn(frame_len)
         + 1j*np.random.randn(frame_len)).astype(np.complex64).tobytes()
stop = threading.Event()
def serve():
    while not stop.is_set():
        if rep.poll(200):
            rep.recv()
            rep.send(frame)
t = threading.Thread(target=serve, daemon=True); t.start()
srate, secs = 11520000.0, 0.01
try:
    r = subprocess.run([sys.executable, bridge,
                        "-p", f"tcp://127.0.0.1:{port}", "-s", str(srate),
                        "-o", out, "--max-seconds", str(secs)],
                       capture_output=True, timeout=60)
finally:
    stop.set(); t.join(2); rep.close(0); ctx.term()
assert r.returncode == 0, r.stderr.decode()
data = open(out, "rb").read()
assert len(data) >= 2 * int(secs * srate), len(data)
assert len(data) % (2 * frame_len) == 0, len(data)
PYEOF
    then
        t_pass "bridge capture mode wrote $(stat -c %s "$TMPBIN") bytes int8 I/Q via ZMQ loopback"
    else
        t_fail "bridge capture mode failed against ZMQ loopback"
    fi
    rm -f "$TMPBIN"
else
    t_skip "bridge capture loopback test (bridge or python deps unavailable)"
fi

section "HackRF capture tooling (RX, verify-by-capture)"
# The RX half of hackrf_transfer is what the capture/verification workflow
# uses (record the cell with -r, decode offline). Informational only.
if have_cmd hackrf_transfer; then
    if hackrf_transfer -h 2>&1 | grep -E '^-r |Receive data into file' >/dev/null 2>&1; then
        t_pass "hackrf_transfer supports RX capture (-r <file>)"
    else
        t_warn "hackrf_transfer help does not show the -r receive option"
    fi
else
    t_warn "hackrf_transfer not in PATH (RX capture unavailable)"
fi

maybe_standalone_summary
