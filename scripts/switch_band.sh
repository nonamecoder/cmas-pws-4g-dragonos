#!/bin/bash
#
# scripts/switch_band.sh - wrapper around config/switch_band.sh
#
# Usage: switch_band.sh <band|earfcn>

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/cmas_common.sh"

if [ -x "$CONFIG_DIR/switch_band.sh" ]; then
    # CLI contract: 'switch_band.sh <band|earfcn>'.  The config helper only
    # takes an explicit EARFCN via 'earfcn <N>', so translate a bare number
    # that is not one of its preset bands (2 3 4 5 7 12 13 28 66) into that
    # form.
    case "${1:-}" in
        ''|*[!0-9]*|2|3|4|5|7|12|13|28|66)
            exec "$CONFIG_DIR/switch_band.sh" "$@" ;;
        *)
            exec "$CONFIG_DIR/switch_band.sh" earfcn "$1" ;;
    esac
fi

# Fallback if the config-scope helper is absent.
ARG="${1:-}"
[ -z "$ARG" ] && { echo "Usage: $(basename "$0") <band|earfcn>"; exit 1; }

case "$ARG" in
    2)   EARFCN="650" ;;
    3)   EARFCN="1575" ;;
    4)   EARFCN="2175" ;;
    5)   EARFCN="2525" ;;
    7)   EARFCN="3350" ;;
    12)  EARFCN="5095" ;;
    13)  EARFCN="5230" ;;
    28)  EARFCN="9410" ;;
    66)  EARFCN="66886" ;;
    *[!0-9]*)
        echo "Usage: $(basename "$0") <band|earfcn>"
        echo "Supported bands: 2, 3, 4, 5, 7, 12, 13, 28, 66"
        exit 1
        ;;
    *)   EARFCN="$ARG" ;;
esac

log_cmd info "Switching to EARFCN $EARFCN ($(earfcn_label "$EARFCN"))"
set_earfcn "$EARFCN"
log_cmd ok "Band switched.  Restart the base station to apply."
