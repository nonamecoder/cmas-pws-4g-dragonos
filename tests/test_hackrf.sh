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
    if grep -E '^[[:space:]]*device_args' "$ENB_HACKRF" | grep -q "tx_port=.*:${EXP_ZMQ_PORT}"; then
        t_pass "device_args tx_port on port $EXP_ZMQ_PORT"
    else
        t_fail "device_args missing tx_port=...:$EXP_ZMQ_PORT"
    fi
    if grep -E '^[[:space:]]*device_args' "$ENB_HACKRF" | grep -q "base_srate=${EXP_SRATE}"; then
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

maybe_standalone_summary
