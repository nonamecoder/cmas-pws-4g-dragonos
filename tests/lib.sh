#!/bin/bash
# tests/lib.sh - shared helpers and expected-default constants for the
# cmas-pws-4g-dragonos self-test suite.
#
# Source this from a test_*.sh script. It provides pass/fail/warn/skip
# counters, coloured output, small config-parsing helpers, and the canonical
# default parameters for this DragonOS box. Sourcing is idempotent.

[ -n "${_CMAS_LIB_SOURCED:-}" ] && return 0
_CMAS_LIB_SOURCED=1

# ---- project location ------------------------------------------------------
# CMAS_ROOT may be overridden in the environment (e.g. to test a checkout in a
# different path). Default to this repo's top directory.
if [ -z "${CMAS_ROOT:-}" ]; then
    _lib_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    CMAS_ROOT="$(cd "$_lib_dir/.." && pwd)"
fi
export CMAS_ROOT
CFG_DIR="$CMAS_ROOT/config"

# ---- canonical default parameters (the spec for this box) ------------------
EXP_MCC="001"
EXP_MNC="01"
EXP_EARFCN="822"            # Band 2 FDD, downlink 1952.2 MHz
EXP_DL_MHZ="1952.2"          # EARFCN 822 downlink
EXP_MSG_ID="0x1112"          # Presidential Alert
EXP_MSG="WIRELESS EMERGENCY ALERT - DRAGONOS"
EXP_ZMQ_PORT="2000"          # HackRF ZMQ tx_port
EXP_ZMQ_TXPORT="tcp://127.0.0.1:2000"
EXP_SRATE="11.52e6"          # base_srate == hackrf_transfer -s 11520000
MSG_MAX_LEN=93               # single-segment SIB12 GSM 7-bit limit

# system srsRAN (must exist, must NOT be rebuilt/modified by this add-on).
# Resolved via PATH so both layouts work: DragonOS deb (/usr/bin) and source
# builds (/usr/local/bin).
SRSENB_BIN="$(command -v srsenb || echo /usr/local/bin/srsenb)"
SRSEPC_BIN="$(command -v srsepc || echo /usr/local/bin/srsepc)"

# ---- counters --------------------------------------------------------------
PASS=0
FAIL=0
WARN=0
SKIP=0

# ---- colours (disabled when not a tty or NO_COLOR set) ---------------------
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    C_RED='\033[0;31m'; C_GRN='\033[0;32m'; C_YEL='\033[1;33m'
    C_CYN='\033[0;36m'; C_DIM='\033[2m'; C_RST='\033[0m'
else
    C_RED=''; C_GRN=''; C_YEL=''; C_CYN=''; C_DIM=''; C_RST=''
fi

section() { printf '\n%b== %s ==%b\n' "$C_CYN" "$1" "$C_RST"; }
t_pass()  { PASS=$((PASS+1)); printf '%b  PASS%b %s\n' "$C_GRN" "$C_RST" "$1"; }
t_fail()  { FAIL=$((FAIL+1)); printf '%b  FAIL%b %s\n' "$C_RED" "$C_RST" "$1"; }
t_warn()  { WARN=$((WARN+1)); printf '%b  WARN%b %s\n' "$C_YEL" "$C_RST" "$1"; }
t_skip()  { SKIP=$((SKIP+1)); printf '%b  SKIP%b %s\n' "$C_DIM" "$C_RST" "$1"; }
t_info()  { printf '%b  ..  %s%b\n' "$C_DIM" "$1" "$C_RST"; }

# ---- small assertions ------------------------------------------------------
have_cmd() { command -v "$1" >/dev/null 2>&1; }

# assert_file PATH DESC  -> pass if regular file exists, else fail
assert_file() {
    if [ -f "$1" ]; then t_pass "$2 ($1)"; return 0
    else t_fail "$2 missing ($1)"; return 1; fi
}

# assert_exe PATH DESC  -> pass if file exists and is executable
assert_exe() {
    if [ -x "$1" ]; then t_pass "$2 executable ($1)"; return 0
    elif [ -f "$1" ]; then t_warn "$2 exists but not executable ($1)"; return 1
    else t_fail "$2 missing ($1)"; return 1; fi
}

# cfg_value FILE KEY -> echo the value of "KEY = value" (ignores #/// comments,
# strips quotes, trailing ';', and inline comments). First match wins.
cfg_value() {
    local file="$1" key="$2"
    [ -f "$file" ] || return 1
    grep -E "^[[:space:]]*${key}[[:space:]]*=" "$file" 2>/dev/null \
        | grep -vE '^[[:space:]]*(#|//)' \
        | head -1 \
        | sed -E "s/^[[:space:]]*${key}[[:space:]]*=[[:space:]]*//; s/;[[:space:]]*$//; s/[[:space:]]*(#|\/\/).*$//; s/^\"//; s/\"[[:space:]]*$//; s/[[:space:]]+$//"
}

# first_existing FILE... -> echo the first path that exists (rc 1 if none)
first_existing() {
    local f
    for f in "$@"; do [ -f "$f" ] && { echo "$f"; return 0; }; done
    return 1
}

# print_summary -> final tally; returns 1 if any FAIL, else 0
print_summary() {
    printf '\n%b------------------------------------------------------------%b\n' "$C_CYN" "$C_RST"
    printf 'Results: %bPASS %d%b  %bFAIL %d%b  %bWARN %d%b  %bSKIP %d%b\n' \
        "$C_GRN" "$PASS" "$C_RST" "$C_RED" "$FAIL" "$C_RST" \
        "$C_YEL" "$WARN" "$C_RST" "$C_DIM" "$SKIP" "$C_RST"
    if [ "$FAIL" -eq 0 ]; then
        printf '%bAll critical checks passed.%b\n' "$C_GRN" "$C_RST"
        return 0
    fi
    printf '%b%d critical check(s) failed - see above.%b\n' "$C_RED" "$FAIL" "$C_RST"
    return 1
}

# Run a standalone test file's summary unless it is being aggregated by
# run-tests.sh (which sets CMAS_TESTS_AGGREGATED=1).
maybe_standalone_summary() {
    [ -n "${CMAS_TESTS_AGGREGATED:-}" ] && return 0
    print_summary
    exit $?
}
