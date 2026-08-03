#!/bin/bash
# tests/test_runtime.sh - checks that only make sense while the cell is running.
# If srsenb/srsepc are not running, everything here is skipped (this is normal
# for a static/offline validation). Run standalone or via tests/run-tests.sh.

set -u
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

section "Runtime (only meaningful while the cell is up)"

enb_up=0; epc_up=0
pgrep -x srsenb >/dev/null 2>&1 && enb_up=1
pgrep -x srsepc >/dev/null 2>&1 && epc_up=1

if [ "$enb_up" -eq 0 ] && [ "$epc_up" -eq 0 ]; then
    t_skip "srsenb/srsepc not running - start with 'cmas4g-start' to run runtime checks"
    maybe_standalone_summary
    return 0 2>/dev/null || exit 0
fi

# Processes
if [ "$epc_up" -eq 1 ]; then t_pass "srsepc running (PID $(pgrep -x srsepc | head -1))"
else t_fail "srsepc not running"; fi
if [ "$enb_up" -eq 1 ]; then t_pass "srsenb running (PID $(pgrep -x srsenb | head -1))"
else t_fail "srsenb not running"; fi

# S1 setup between eNB and EPC
EPC_LOG="$(first_existing /tmp/cmas_epc.log /tmp/epc.log /tmp/epc_stdout.log)" || true
if [ -n "${EPC_LOG:-}" ]; then
    t_info "reading EPC log: $EPC_LOG"
    if grep -q "S1 Setup Response" "$EPC_LOG" 2>/dev/null; then
        t_pass "S1 Setup Response seen in EPC log (eNB attached to core)"
    else
        t_warn "no 'S1 Setup Response' in EPC log yet (cell may be starting)"
    fi
else
    t_warn "epc.log not found in /tmp"
fi

# SIB12 / CMAS activity in the eNB logs
ENB_LOG="$(first_existing /tmp/cmas_enb.log /tmp/enb.log /tmp/enb_stdout.log /tmp/enb_output.log)" || true
if [ -n "${ENB_LOG:-}" ]; then
    t_info "reading eNB log: $ENB_LOG"
    if grep -qiE 'sib12|cmas|warning' "$ENB_LOG" 2>/dev/null; then
        t_pass "SIB12/CMAS activity present in eNB log"
    else
        t_warn "no SIB12/CMAS lines in eNB log yet (give it a modification period)"
    fi
else
    t_warn "no eNB log found in /tmp (enb.log / enb_stdout.log)"
fi

# RF front-end hints
if [ "$enb_up" -eq 1 ]; then
    if ss -tlnH 2>/dev/null | grep ":${EXP_ZMQ_PORT}[[:space:]]" >/dev/null 2>&1; then
        t_info "ZMQ port $EXP_ZMQ_PORT is listening - HackRF path active"
    elif have_cmd uhd_find_devices && uhd_find_devices 2>/dev/null | grep -iE 'b200|b210' >/dev/null 2>&1; then
        t_info "USRP B200/B210 detected - USRP path active"
    fi
fi

maybe_standalone_summary
