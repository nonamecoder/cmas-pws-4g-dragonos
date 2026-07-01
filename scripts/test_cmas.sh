#!/bin/bash
#
# test_cmas.sh - comprehensive CMAS/ETWS system validation

set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
source "$PROJECT_ROOT/scripts/cmas_common.sh"

PASS=0
FAIL=0

test_header() {
    echo ""
    echo "================================================================"
    echo "$1"
    echo "================================================================"
}

test_pass() { echo -e "\033[0;32m\u2713 PASS\033[0m: $1"; ((PASS++)); }
test_fail() { echo -e "\033[0;31m\u2717 FAIL\033[0m: $1"; ((FAIL++)); }
test_warn() { echo -e "\033[1;33m\u26a0 WARN\033[0m: $1"; }

# Test 1: SDR hardware detection -------------------------------------------
test_header "Test 1: SDR Hardware Detection"
mode="$(get_rf_mode)"
if [ "$mode" = "hackrf" ]; then
    if have_cmd hackrf_info && hackrf_info >/dev/null 2>&1; then
        test_pass "HackRF detected"
    else
        test_warn "HackRF not detected (may be disconnected or no permissions)"
    fi
else
    if have_cmd uhd_find_devices && uhd_find_devices 2>/dev/null | grep -qi 'b200\|b210'; then
        test_pass "USRP B210 detected"
    else
        test_warn "USRP B210 not detected (may be in use or disconnected)"
    fi
fi

# Test 2: srsRAN installation ----------------------------------------------
test_header "Test 2: srsRAN Installation"
if have_cmd srsenb && have_cmd srsepc; then
    test_pass "srsRAN binaries (srsenb, srsepc) found"
    srsenb --version 2>&1 | head -2
else
    test_fail "srsRAN not properly installed"
fi

# Test 3: configuration files ----------------------------------------------
test_header "Test 3: Configuration Files"
for f in "$EPC_CONF" "$SIB_CONF" "$(active_enb_conf)" "$USER_DB" "$RR_CONF"; do
    if [ -f "$f" ]; then
        test_pass "$(basename "$f") exists"
    else
        test_fail "$(basename "$f") missing"
    fi
done

# Test 4: SIB12 / CMAS configuration ---------------------------------------
test_header "Test 4: SIB12/CMAS Configuration"
if grep -q "sib12" "$SIB_CONF" 2>/dev/null; then
    test_pass "SIB12 section found"

    MSG_ID="$(get_msg_id)"
    if [ "$MSG_ID" = "$DEFAULT_MSG_ID" ]; then
        test_pass "Presidential Alert message ID ($DEFAULT_MSG_ID) configured"
    else
        test_warn "Non-Presidential message ID: $MSG_ID"
    fi

    if cmas_enabled; then
        test_pass "SIB12 scheduled in SIB1 si_mapping_info"
    else
        test_warn "SIB12 present but not scheduled (alerts will not be broadcast)"
    fi
else
    test_fail "SIB12 section not found"
fi

# Test 5: EPC status -------------------------------------------------------
test_header "Test 5: EPC Status"
if is_running srsepc; then
    test_pass "srsEPC is running (PID $(pgrep -x srsepc))"
    if grep -q "S1 Setup Response" "$EPC_OUT" 2>/dev/null || grep -q "S1 Setup Response" "$EPC_LOG" 2>/dev/null; then
        test_pass "S1 Setup Response seen"
    else
        test_warn "No S1 Setup Response yet (may still be starting)"
    fi
else
    test_fail "srsEPC is not running"
fi

# Test 6: eNB status -------------------------------------------------------
test_header "Test 6: eNB Status"
if is_running srsenb; then
    test_pass "srsENB is running (PID $(pgrep -x srsenb))"

    if grep -q "Setting frequency" "$ENB_OUT" 2>/dev/null || grep -q "Setting frequency" "$ENB_LOG" 2>/dev/null; then
        test_pass "eNB has set RF frequency"
        grep "Setting frequency" "$ENB_OUT" "$ENB_LOG" 2>/dev/null | tail -1
    fi

    if grep -qi "sib12\|cmas\|warning" "$ENB_LOG" 2>/dev/null || grep -qi "sib12\|cmas\|warning" "$ENB_OUT" 2>/dev/null; then
        test_pass "SIB12/CMAS activity logged"
    else
        test_warn "No SIB12/CMAS log activity yet (may need more runtime)"
    fi
else
    test_fail "srsENB is not running"
fi

# Test 7: network / RF configuration ---------------------------------------
test_header "Test 7: Network Configuration"
MCC="$(get_mcc)"; MNC="$(get_mnc)"
[ -n "$MCC" ] && [ -n "$MNC" ] && test_pass "PLMN: $MCC-$MNC"

EARFCN="$(get_earfcn)"
[ -n "$EARFCN" ] && test_pass "EARFCN: $EARFCN ($(earfcn_label "$EARFCN"))"

TX_GAIN="$(get_tx_gain)"
[ -n "$TX_GAIN" ] && test_pass "TX Gain: ${TX_GAIN} dB"

# Test 8: CMAS message content ---------------------------------------------
test_header "Test 8: CMAS Message Content"
WARNING_MSG="$(get_msg)"
echo "  Message: \"$WARNING_MSG\""
MSG_LEN="${#WARNING_MSG}"
if [ "$MSG_LEN" -le 93 ]; then
    test_pass "Message length OK ($MSG_LEN chars, max 93)"
else
    test_warn "Message may be truncated ($MSG_LEN chars, recommended max 93)"
fi

# Summary ------------------------------------------------------------------
test_header "Test Summary"
echo -e "\033[0;32mPassed: $PASS\033[0m"
echo -e "\033[0;31mFailed: $FAIL\033[0m"

if [ "$FAIL" -eq 0 ]; then
    echo ""
    echo -e "\033[0;32m\u2713 All critical tests passed.\033[0m"
    echo "  The system is ready for CMAS/ETWS transmission research."
    echo ""
    echo "Next steps:"
    echo "  1. Confirm the SDR and UE are in a Faraday cage."
    echo "  2. Run: sudo cmas-start"
    echo "  3. Monitor: sudo tail -f $ENB_OUT"
else
    echo ""
    echo -e "\033[1;33m\u26a0 Some tests failed.\033[0m"
    echo "  Review the issues above before transmitting."
fi

exit 0
