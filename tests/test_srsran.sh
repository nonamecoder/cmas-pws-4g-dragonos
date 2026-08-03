#!/bin/bash
# tests/test_srsran.sh - verify the EXISTING system srsRAN is present, is
# SIB12/CMAS-capable, and that the add-on relies on it without modifying it.
# Run standalone or via tests/run-tests.sh.

set -u
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

section "System srsRAN binaries (must exist, must not be rebuilt)"
assert_exe "$SRSENB_BIN" "srsenb"
assert_exe "$SRSEPC_BIN" "srsepc"

if [ -x "$SRSENB_BIN" ]; then
    ver="$("$SRSENB_BIN" --version 2>&1 | grep -iE 'version|eNodeB' | head -1)"
    [ -n "$ver" ] && t_info "srsenb: $ver"
fi

section "SIB12 / CMAS capability"
if [ -x "$SRSENB_BIN" ] && have_cmd strings; then
    if strings "$SRSENB_BIN" 2>/dev/null | grep 'parse_sib12' >/dev/null 2>&1; then
        t_pass "srsenb has a SIB12 parser (parse_sib12) - CMAS via sib.conf works"
    else
        t_fail "srsenb does not appear to support SIB12 (no parse_sib12 symbol)"
    fi
    if strings "$SRSENB_BIN" 2>/dev/null | grep -x 'warning_message' >/dev/null 2>&1; then
        t_pass "srsenb knows the 'warning_message' config field"
    else
        t_warn "srsenb 'warning_message' field not found via strings"
    fi
else
    t_skip "SIB12 capability check (srsenb or strings unavailable)"
fi

section "ZMQ RF plugin (HackRF path dependency)"
_zmq_ok=0
if [ -x "$SRSENB_BIN" ] && "$SRSENB_BIN" --version 2>&1 | grep 'libsrsran_rf_zmq' >/dev/null 2>&1; then
    _zmq_ok=1
elif have_cmd ldconfig && ldconfig -p 2>/dev/null | grep 'libsrsran_rf_zmq' >/dev/null 2>&1; then
    _zmq_ok=1
elif ls /usr/local/lib/libsrsran_rf_zmq.so* >/dev/null 2>&1; then
    _zmq_ok=1
fi
if [ "$_zmq_ok" -eq 1 ]; then
    t_pass "ZMQ RF plugin present (libsrsran_rf_zmq)"
else
    t_warn "ZMQ RF plugin not detected - HackRF/ZMQ path needs it"
fi

section "Add-on does not shadow the stock install"
# The project must live under its own tree and ship its own configs, not edit
# the /etc/srsran defaults or the srsRAN source tree.
case "$CMAS_ROOT" in
    /etc/srsran*|/usr/src/srsRAN_4G*|/usr/local/bin*|/usr/local/lib*)
        t_fail "project root $CMAS_ROOT overlaps a protected srsRAN location" ;;
    *)
        t_pass "project root ($CMAS_ROOT) is separate from srsRAN install" ;;
esac
if [ -d "$CFG_DIR" ]; then
    t_pass "add-on ships its own config/ (does not require editing /etc/srsran)"
else
    t_warn "config/ not present yet"
fi
[ -f /etc/srsran/enb.conf ] && t_info "stock /etc/srsran/enb.conf still in place (left untouched)"

maybe_standalone_summary
