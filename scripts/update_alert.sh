#!/bin/bash
#
# scripts/update_alert.sh - update the CMAS warning message from the CLI
#
# Usage: update_alert.sh "New message text" [--restart]

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/cmas_common.sh"

RESTART=0
MSG=""

for arg in "$@"; do
    if [ "$arg" = "--restart" ]; then
        RESTART=1
    else
        MSG="$arg"
    fi
done

if [ -z "$MSG" ]; then
    echo "Usage: $(basename "$0") \"New alert message text\" [--restart]"
    exit 1
fi

if [ "${#MSG}" -gt 93 ]; then
    log_cmd warn "Message is ${#MSG} characters (recommended max 93 for a single-segment GSM-7 SIB12)."
fi

log_cmd info "Updating warning_message in $SIB_CONF"
set_msg "$MSG"
log_cmd ok "Alert message updated to: \"$MSG\""

if [ "$RESTART" -eq 1 ]; then
    require_root
    log_cmd info "Restarting base station to apply changes ..."
    "$STOP_CMAS" >/dev/null 2>&1 || true
    sleep 2
    "$START_CMAS" usrp >/dev/null 2>&1 &
else
    echo "Run 'sudo $STOP_CMAS; sudo $START_CMAS usrp|hackrf' to apply, or pass --restart."
fi
