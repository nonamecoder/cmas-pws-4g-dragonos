#!/bin/bash
# tests/run-tests.sh - self-test runner for the cmas-pws-4g-dragonos add-on.
#
# Runs layered checks and prints one combined summary:
#   layout  -> project files present
#   config  -> PLMN 001-01, test IMSI, EARFCN 650, scheduled SIB12 / 0x1112
#   srsran  -> system srsRAN present, SIB12-capable, install untouched
#   hackrf  -> ZMQ tx_port / base_srate contract, bridge present
#   runtime -> (only if the cell is running) processes, S1, SIB12 activity
#
# Usage:
#   ./run-tests.sh            # all checks (also: cmas-test)
#   ./run-tests.sh --static   # everything except runtime (safe offline)
#   ./run-tests.sh --runtime  # only runtime checks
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
    -h|--help)
        sed -n '2,20p' "$HERE/$(basename "$0")" | sed 's/^# \{0,1\}//'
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
        run_suite test_srsran.sh
        run_suite test_hackrf.sh
        run_suite test_runtime.sh
        ;;
    static)
        run_suite test_layout.sh
        run_suite test_config.sh
        run_suite test_srsran.sh
        run_suite test_hackrf.sh
        ;;
    runtime)
        run_suite test_runtime.sh
        ;;
esac

printf '\n%b' "$C_YEL"
echo "Reminder: transmit ONLY inside a Faraday cage. See docs/SAFETY_AND_LEGAL.md"
printf '%b' "$C_RST"

print_summary
exit $?
