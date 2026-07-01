#!/bin/bash
#
# scripts/verify_cmas.sh - quick status check of the CMAS/ETWS setup

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/cmas_common.sh"

printf "\n%b\n" "${CYAN}=================================================================${NC}"
printf "%b\n" "${CYAN}  CMAS/ETWS Verification${NC}"
printf "%b\n" "${CYAN}=================================================================${NC}"

echo ""
echo "=== srsRAN installation ==="
if check_srsran; then
    log_cmd ok "srsenb / srsepc present in /usr/local/bin"
else
    log_cmd err "Missing system srsRAN binaries"
fi

echo ""
echo "=== Configuration files ==="
for f in "$ENB_USRP_CONF" "$ENB_HACKRF_CONF" "$SIB_CONF" "$EPC_CONF" "$USER_DB"; do
    if [ -f "$f" ]; then
        log_cmd ok "$(basename "$f") present"
    else
        log_cmd err "$(basename "$f") missing"
    fi
done

echo ""
echo "=== SIB12 / CMAS ==="
if grep -qE '^[[:space:]]*sib12[[:space:]]*=' "$SIB_CONF"; then
    log_cmd ok "sib12 block present"
else
    log_cmd err "sib12 block missing"
fi

if cmas_enabled; then
    log_cmd ok "SIB12 is scheduled in SIB1"
else
    log_cmd warn "SIB12 is NOT scheduled (alerts will not broadcast)"
fi

msgid="$(get_msg_id)"
if [ -n "$msgid" ]; then
    log_cmd ok "message_id = $msgid ($(cmas_type_name "$msgid"))"
else
    log_cmd err "message_id not set"
fi

echo ""
echo "=== Current parameters ==="
printf "  PLMN:    %s-%s\n" "$(get_mcc)" "$(get_mnc)"
printf "  EARFCN:  %s (%s)\n" "$(get_earfcn)" "$(earfcn_label "$(get_earfcn)")"
printf "  TX gain: %s dB\n" "$(get_tx_gain)"
printf "  Message: \"%s\"\n" "$(get_msg)"

echo ""
echo "=== Process status ==="
for proc in srsepc srsenb hackrf_transfer; do
    if is_running "$proc"; then
        log_cmd ok "$proc running (PID $(pgrep -x "$proc"))"
    else
        log_cmd warn "$proc not running"
    fi
done

printf "\n%b\n" "${CYAN}=================================================================${NC}"
