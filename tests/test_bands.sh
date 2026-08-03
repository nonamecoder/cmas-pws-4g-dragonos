#!/bin/bash
# tests/test_bands.sh - verify the LTE band / EARFCN switching feature:
#   - cmas_common.sh EARFCN helpers (band, DL MHz/Hz, label)
#   - config/switch_band.sh presets, explicit EARFCN, and error handling
# switch_band.sh runs against a temporary copy of the configs (CMAS_CONF_DIR),
# so the live config/ files are never modified.
# Run standalone or via tests/run-tests.sh.

set -u
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
source "$CMAS_ROOT/scripts/cmas_common.sh"

SWITCH_BAND="$CFG_DIR/switch_band.sh"

# -------- EARFCN helpers (cmas_common.sh) -----------------------------------
section "EARFCN helpers (cmas_common.sh)"

# band <earfcn> <expected-band> : one row per supported switch preset
check_band() {  # earfcn expected_band
    local got; got="$(earfcn_band "$1")"
    if [ "$got" = "$2" ]; then t_pass "earfcn_band $1 = band $2"
    else t_fail "earfcn_band $1 = '$got' (expected $2)"; fi
}
check_band 650   2
check_band 1575  3
check_band 2175  4
check_band 2525  5
check_band 3350  7
check_band 5095  12
check_band 5230  13
check_band 9410  28
check_band 66886 66

check_mhz() {  # earfcn expected_mhz
    local got; got="$(earfcn_dl_mhz "$1")"
    if [ "$got" = "$2" ]; then t_pass "earfcn_dl_mhz $1 = $2 MHz"
    else t_fail "earfcn_dl_mhz $1 = '$got' (expected $2)"; fi
}
check_mhz 650   1935.0
check_mhz 1575  1842.5
check_mhz 2175  2132.5
check_mhz 2525  881.5
check_mhz 3350  2680.0
check_mhz 5095  737.5
check_mhz 5230  751.0
check_mhz 9410  778.0
check_mhz 66886 2155.0

_hz="$(earfcn_dl_hz 650)"
[ "$_hz" = "1935000000" ] \
    && t_pass "earfcn_dl_hz 650 = 1935000000" \
    || t_fail "earfcn_dl_hz 650 = '$_hz' (expected 1935000000)"

_lbl="$(earfcn_label 650)"
[ "$_lbl" = "Band 2 (1935.0 MHz)" ] \
    && t_pass "earfcn_label 650 = '$_lbl'" \
    || t_fail "earfcn_label 650 = '$_lbl'"

# invalid EARFCNs are rejected (non-numeric, empty, out of every range)
if earfcn_band abc >/dev/null 2>&1; then t_fail "earfcn_band abc accepted"
else t_pass "earfcn_band abc rejected"; fi
if earfcn_band "" >/dev/null 2>&1; then t_fail "earfcn_band '' accepted"
else t_pass "earfcn_band '' rejected"; fi
if earfcn_dl_mhz 9999 >/dev/null 2>&1; then t_fail "earfcn_dl_mhz 9999 accepted"
else t_pass "earfcn_dl_mhz 9999 rejected (no known band)"; fi

# -------- switch_band.sh on a temporary config dir ---------------------------
section "switch_band.sh (temp config dir)"

if [ ! -f "$SWITCH_BAND" ]; then
    t_fail "config/switch_band.sh missing ($SWITCH_BAND)"
else
    TMPD="$(mktemp -d)"
    for f in enb.conf enb_usrp.conf enb_hackrf.conf rr.conf; do
        cp "$CFG_DIR/$f" "$TMPD/$f"
    done

    # earfcn written to all four configs?
    check_written() {  # expected_earfcn label
        local n="$1" label="$2" f v ok=1
        for f in enb.conf enb_usrp.conf enb_hackrf.conf rr.conf; do
            v="$(grep -oE 'dl_earfcn[[:space:]]*=[[:space:]]*[0-9]+' "$TMPD/$f" | grep -oE '[0-9]+$' | sort -u)"
            if [ "$v" != "$n" ]; then ok=0; t_fail "$label: $f has dl_earfcn '$v' (expected $n)"; fi
        done
        [ "$ok" -eq 1 ] && t_pass "$label: dl_earfcn = $n in all eNB/rr configs"
    }

    # every documented preset band -> EARFCN
    for pair in 2:650 3:1575 4:2175 5:2525 7:3350 12:5095 13:5230 28:9410 66:66886; do
        b="${pair%%:*}"; n="${pair##*:}"
        if CMAS_CONF_DIR="$TMPD" bash "$SWITCH_BAND" "$b" >/dev/null 2>&1; then
            check_written "$n" "band $b"
        else
            t_fail "switch_band.sh $b exited non-zero"
        fi
    done

    # explicit EARFCN + frequency report
    out="$(CMAS_CONF_DIR="$TMPD" bash "$SWITCH_BAND" earfcn 5230 2>&1)"
    if [ $? -eq 0 ] && grep -q "Band 13" <<<"$out" && grep -q "751.0" <<<"$out"; then
        t_pass "switch_band.sh earfcn 5230 reports Band 13 / 751.0 MHz"
    else
        t_fail "switch_band.sh earfcn 5230 output wrong: $out"
    fi
    check_written 5230 "earfcn 5230"

    # errors: unknown band, non-numeric EARFCN
    if CMAS_CONF_DIR="$TMPD" bash "$SWITCH_BAND" 99 >/dev/null 2>&1; then
        t_fail "unknown band 99 accepted"
    else t_pass "unknown band 99 rejected"; fi
    if CMAS_CONF_DIR="$TMPD" bash "$SWITCH_BAND" earfcn abc >/dev/null 2>&1; then
        t_fail "non-numeric EARFCN accepted"
    else t_pass "non-numeric EARFCN rejected"; fi

    # wrapper scripts/switch_band.sh forwards to the config helper
    if [ -x "$SWITCH_BAND" ]; then
        if CMAS_CONF_DIR="$TMPD" bash "$CMAS_ROOT/scripts/switch_band.sh" 5 >/dev/null 2>&1; then
            check_written 2525 "scripts/switch_band.sh 5 (wrapper)"
        else
            t_fail "scripts/switch_band.sh wrapper exited non-zero"
        fi
    else
        t_warn "config/switch_band.sh not executable - wrapper fallback untested"
    fi

    rm -rf "$TMPD"
fi

maybe_standalone_summary
