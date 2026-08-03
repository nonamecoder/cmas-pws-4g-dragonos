#!/bin/bash
#
# monitor.sh - tail live CMAS/ETWS logs
#
# Usage: monitor.sh [enb|epc|hackrf|all]
#
# Logs are written by start_cmas.sh to $LOG_DIR (/tmp):
#   cmas_enb.log / cmas_epc.log / cmas_hackrf.log

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/cmas_common.sh"

ENB_LOG="$LOG_DIR/cmas_enb.log"
EPC_LOG="$LOG_DIR/cmas_epc.log"
HACKRF_LOG="$LOG_DIR/cmas_hackrf.log"

MODE="${1:-enb}"

tail_log() {  # path
    if [ -f "$1" ]; then
        tail -f "$1"
    else
        log_cmd err "No log yet: $1 (is the cell running?)"
        exit 1
    fi
}

case "$MODE" in
    enb)    tail_log "$ENB_LOG" ;;
    epc)    tail_log "$EPC_LOG" ;;
    hackrf) tail_log "$HACKRF_LOG" ;;
    all)
        log_cmd info "Tailing all CMAS logs (Ctrl+C to exit)"
        exec tail -n 20 -F "$ENB_LOG" "$EPC_LOG" "$HACKRF_LOG" 2>/dev/null
        ;;
    *)
        echo "Usage: $(basename "$0") [enb|epc|hackrf|all]"
        exit 1
        ;;
esac
