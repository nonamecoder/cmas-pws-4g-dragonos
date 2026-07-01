#!/bin/bash
#
# scripts/switch_band.sh - wrapper around config/switch_band.sh
#
# Usage: switch_band.sh <band|earfcn>

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/cmas_common.sh"

if [ -x "$CONFIG_DIR/switch_band.sh" ]; then
    exec "$CONFIG_DIR/switch_band.sh" "$@"
fi

# Fallback if the config-scope helper is absent.
ARG="${1:-}"
[ -z "$ARG" ] && { echo "Usage: $(basename "$0") <band|earfcn>"; exit 1; }

case "$ARG" in
    2)   EARFCN="650" ;;
    4)   EARFCN="2175" ;;
    5)   EARFCN="2525" ;;
    7)   EARFCN="3350" ;;
    12)  EARFCN="5095" ;;
    13)  EARFCN="5230" ;;
    66)  EARFCN="66886" ;;
    *[!0-9]*)
        echo "Usage: $(basename "$0") <band|earfcn>"
        echo "Supported bands: 2, 4, 5, 7, 12, 13, 66"
        exit 1
        ;;
    *)   EARFCN="$ARG" ;;
esac

log_cmd info "Switching to EARFCN $EARFCN ($(earfcn_label "$EARFCN"))"
set_earfcn "$EARFCN"
log_cmd ok "Band switched.  Restart the base station to apply."
