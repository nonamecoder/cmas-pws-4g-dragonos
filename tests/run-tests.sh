#!/bin/bash
# tests/run-tests.sh - self-test runner for the cmas-pws-4g-dragonos add-on.
#
# Runs layered checks and prints one combined summary:
#   layout  -> project files present
#   config  -> PLMN 404-20, test IMSI, EARFCN 822, scheduled SIB12 / 0x1112
#   serial  -> serial-number auto-increment helpers (temp state, non-destructive)
#   bands   -> EARFCN helpers + switch_band.sh band switching (temp configs)
#   ux      -> --help exits, RF confirmation gate, verify exit codes, clock
#              rewrite, capture defaults (temp trees, no RF)
#   srsran  -> system srsRAN present, SIB12-capable, install untouched
#   hackrf  -> ZMQ tx_port / base_srate contract, bridge present, int8 path
#   bridge  -> end-to-end .bin capture over a ZMQ loopback (no RF)
#   verify  -> (root) software E2E: live ZMQ cell capture + offline SIB1 decode
#   runtime -> (only if the cell is running) processes, S1, SIB12 activity
#
# Usage:
#   ./run-tests.sh            # all checks (also: cmas4g-test)
#   ./run-tests.sh --static   # everything except runtime/verify (safe offline)
#   ./run-tests.sh --runtime  # only runtime checks
#   ./run-tests.sh --verify   # only the software E2E ZMQ verify suite
#   ./run-tests.sh --help
#
# Exit status is non-zero if any critical check FAILs.

set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

MODE="all"
case "${1:-}" in
    ""|--all)    MODE="all" ;;
    --static)    MODE="static" ;;
    --runtime)   MODE="runtime" ;;
    --verify)    MODE="verify" ;;
    -h|--help)
        sed -n '2,21p' "$HERE/$(basename "$0")" | sed 's/^# \{0,1\}//'
        exit 0 ;;
    *)
        echo "Unknown option: $1 (try --help)" >&2; exit 2 ;;
esac

# Aggregate mode: child test files share counters and skip their own summary.
export CMAS_TESTS_AGGREGATED=1
# shellcheck source=lib.sh
source "$HERE/lib.sh"

printf '%b' "$C_CYN"
cat <<'BANNER'
================================================================
  cmas-pws-4g-dragonos - self test
  CMAS/ETWS add-on over the existing system srsRAN 4G
================================================================
BANNER
printf '%b' "$C_RST"
t_info "project root: $CMAS_ROOT"
t_info "mode: $MODE"

run_suite() {  # file
    local f="$HERE/$1"
    if [ -f "$f" ]; then
        # shellcheck disable=SC1090
        source "$f"
    else
        t_fail "missing test file: $1"
    fi
}

case "$MODE" in
    all)
        run_suite test_layout.sh
        run_suite test_config.sh
        run_suite test_serial.sh
        run_suite test_bands.sh
        run_suite test_ux_safety.sh
        run_suite test_srsran.sh
        run_suite test_hackrf.sh
        run_suite test_bridge_capture.sh
        # Software E2E (no RF) but needs root + srsRAN binaries: starts its own
        # ZMQ cell, captures, decodes SIB1 offline. Self-SKIPs otherwise.
        run_suite zmq_verify_4g.sh
        run_suite test_runtime.sh
        ;;
    static)
        run_suite test_layout.sh
        run_suite test_config.sh
        run_suite test_serial.sh
        run_suite test_bands.sh
        run_suite test_ux_safety.sh
        run_suite test_srsran.sh
        run_suite test_hackrf.sh
        run_suite test_bridge_capture.sh
        ;;
    runtime)
        run_suite test_runtime.sh
        ;;
    verify)
        run_suite zmq_verify_4g.sh
        ;;
esac

printf '\n%b' "$C_YEL"
echo "Reminder: transmit ONLY inside a Faraday cage. See docs/SAFETY_AND_LEGAL.md"
printf '%b' "$C_RST"

print_summary
exit $?
