#!/bin/bash
#
# scripts/verify_cmas.sh - status check of the CMAS/ETWS setup
#
# Checks the srsRAN install, the config files, the SIB12/CMAS scheduling and
# the process state. This is a configuration/process audit: it does NOT
# decode anything off the air - use a handset or tests/zmq_verify_4g.sh for
# proof of an actual broadcast.
#
# Exit status: 0 when every critical check passes, 1 otherwise (missing
# binaries/configs, sib12 block missing, SIB12 not scheduled, message_id
# unset, or a process down while the cell is (partly) up).
#
# Usage: verify_cmas.sh [-h|--help]

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/cmas_common.sh"

case "${1:-}" in
    -h|--help)
        cat <<EOF
Usage: $(basename "$0")

Audit the CMAS/ETWS setup: srsRAN binaries, config files, SIB12 scheduling,
current parameters, and process state. Prints a report and exits 0 when all
critical checks pass, 1 otherwise.
EOF
        exit 0
        ;;
esac

rc=0

printf "\n%b\n" "${CYAN}=================================================================${NC}"
printf "%b\n" "${CYAN}  CMAS/ETWS Verification${NC}"
printf "%b\n" "${CYAN}=================================================================${NC}"

echo ""
echo "=== srsRAN installation ==="
if check_srsran; then
    log_cmd ok "srsenb / srsepc present ($(command -v srsenb), $(command -v srsepc))"
else
    log_cmd err "Missing system srsRAN binaries"
    rc=1
fi

echo ""
echo "=== Configuration files ==="
for f in "$ENB_USRP_CONF" "$ENB_HACKRF_CONF" "$SIB_CONF" "$EPC_CONF" "$USER_DB"; do
    if [ -f "$f" ]; then
        log_cmd ok "$(basename "$f") present"
    else
        log_cmd err "$(basename "$f") missing"
        rc=1
    fi
done

echo ""
echo "=== SIB12 / CMAS ==="
if grep -qE '^[[:space:]]*sib12[[:space:]]*=' "$SIB_CONF" 2>/dev/null; then
    log_cmd ok "sib12 block present"
else
    log_cmd err "sib12 block missing"
    rc=1
fi

if cmas_enabled; then
    log_cmd ok "SIB12 is scheduled in SIB1"
else
    log_cmd err "SIB12 is NOT scheduled (alerts will not broadcast)"
    rc=1
fi

msgid="$(get_msg_id)"
if [ -n "$msgid" ]; then
    log_cmd ok "message_id = $msgid ($(cmas_type_name "$msgid"))"
else
    log_cmd err "message_id not set"
    rc=1
fi

echo ""
echo "=== Current parameters ==="
printf "  PLMN:    %s-%s\n" "$(get_mcc)" "$(get_mnc)"
printf "  EARFCN:  %s (%s)\n" "$(get_earfcn)" "$(earfcn_label "$(get_earfcn)")"
printf "  TX gain: %s dB (B210 range 0-89.8 dB; start low - docs/SAFETY_AND_LEGAL.md)\n" "$(get_tx_gain)"
printf "  Clock:   %s (USRP device_args)\n" "$(get_clock)"
printf "  Message: \"%s\"\n" "$(get_msg)"

echo ""
echo "=== Process status ==="
# A cell is "supposed to be running" when any of its processes is up or a
# pidfile from a previous start is still around. In that case every expected
# process must be up; a stopped cell (nothing running, no pidfiles) is only
# reported, not failed. hackrf_transfer is only expected on the HackRF path
# (srsenb started with enb_hackrf.conf, or a hackrf pidfile left behind), and
# even then only mandatory when a HackRF device is actually attached - see
# hackrf_tx_state in cmas_common.sh (ZMQ-only software mode).
cell_expected=0
for proc in srsepc srsenb hackrf_transfer; do
    is_running "$proc" && cell_expected=1
done
for pf in "$CMAS4G_PID_EPC" "$CMAS4G_PID_ENB" "$CMAS4G_PID_HACKRF"; do
    [ -f "$pf" ] && cell_expected=1
done

hackrf_expected=0
if pgrep -a srsenb 2>/dev/null | grep -q "enb_hackrf.conf"; then
    hackrf_expected=1
fi
[ -f "$CMAS4G_PID_HACKRF" ] && hackrf_expected=1

check_proc() {  # proc expected_flag
    local proc="$1" expected="$2"
    if is_running "$proc"; then
        log_cmd ok "$proc running (PID $(pgrep -x "$proc" | head -n 1))"
    elif [ "$expected" -eq 1 ]; then
        log_cmd err "$proc not running (cell is partly up - crashed process or stale pidfile?)"
        rc=1
    else
        log_cmd warn "$proc not running (cell stopped)"
    fi
}

check_proc srsepc "$cell_expected"
check_proc srsenb "$cell_expected"
if [ "$hackrf_expected" -eq 1 ]; then
    # hackrf_transfer is only mandatory when a HackRF is actually attached.
    # Without a device the cell is a legitimate ZMQ-only software cell
    # (start_cmas.sh hackrf mode leaves it up on purpose; nothing radiates).
    case "$(hackrf_tx_state)" in
        running)
            log_cmd ok "hackrf_transfer running (PID $(pgrep -x hackrf_transfer | head -n 1))" ;;
        zmq-only)
            log_cmd info "hackrf_transfer not running: ZMQ-only software mode (no HackRF attached)" ;;
        *)
            log_cmd err "hackrf_transfer not running (cell is partly up - crashed process or stale pidfile?)"
            rc=1 ;;
    esac
else
    if is_running hackrf_transfer; then
        log_cmd ok "hackrf_transfer running (PID $(pgrep -x hackrf_transfer | head -n 1))"
    else
        log_cmd warn "hackrf_transfer not running (only expected on the HackRF path)"
    fi
fi

printf "\n%b\n" "${CYAN}=================================================================${NC}"
if [ "$rc" -eq 0 ]; then
    log_cmd ok "Verification passed."
else
    log_cmd err "Verification FAILED (one or more critical checks above)."
fi
exit "$rc"
