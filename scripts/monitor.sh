#!/bin/bash
#
# monitor.sh - tail live CMAS/ETWS logs
#
# Usage: monitor.sh [enb|epc|hackrf|all]

set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
source "$PROJECT_ROOT/scripts/cmas_common.sh"

MODE="${1:-enb}"

case "$MODE" in
    enb)
        [ -f "$ENB_OUT" ] || { cmas_err "No eNB stdout log yet: $ENB_OUT"; exit 1; }
        tail -f "$ENB_OUT"
        ;;
    epc)
        [ -f "$EPC_OUT" ] || { cmas_err "No EPC stdout log yet: $EPC_OUT"; exit 1; }
        tail -f "$EPC_OUT"
        ;;
    hackrf)
        [ -f "$HACKRF_OUT" ] || { cmas_err "No HackRF log yet: $HACKRF_OUT"; exit 1; }
        tail -f "$HACKRF_OUT"
        ;;
    all)
        cmas_info "Showing recent lines from all logs (Ctrl+C to exit)"
        tail -n 20 -F "$ENB_OUT" "$EPC_OUT" "$HACKRF_OUT" "$BRIDGE_OUT" 2>/dev/null
        ;;
    *)
        echo "Usage: $(basename "$0") [enb|epc|hackrf|all]"
        exit 1
        ;;
esac
