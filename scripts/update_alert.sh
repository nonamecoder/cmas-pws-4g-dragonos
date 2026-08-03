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
MSG_SET=0

for arg in "$@"; do
    if [ "$arg" = "--restart" ]; then
        RESTART=1
    elif [ "$MSG_SET" -eq 0 ]; then
        MSG="$arg"
        MSG_SET=1
    else
        log_cmd err "Only one message argument allowed (quote the full message): unexpected '$arg'"
        echo "Usage: $(basename "$0") \"New alert message text\" [--restart]" >&2
        exit 1
    fi
done

if [ -z "$MSG" ]; then
    echo "Usage: $(basename "$0") \"New alert message text\" [--restart]"
    exit 1
fi

if ! validate_alert_msg "$MSG"; then
    exit 1
fi

log_cmd info "Updating warning_message in $SIB_CONF"
set_msg "$MSG"
log_cmd ok "Alert message updated to: \"$MSG\""

if [ "$RESTART" -eq 1 ]; then
    require_root
    RF_MODE="$(get_rf_mode)"
    log_cmd info "Restarting base station ($RF_MODE) to apply changes ..."
    "$STOP_CMAS" >/dev/null 2>&1 || true
    sleep 2
    "$START_CMAS" "$RF_MODE" >/dev/null 2>&1 &
else
    echo "Run 'sudo $STOP_CMAS; sudo $START_CMAS usrp|hackrf' to apply, or pass --restart."
fi
