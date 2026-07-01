#!/bin/bash
#
# start_enb.sh - start just the srsENB base station
#
# Defaults to the USRP B210 config. Override with:
#   CMAS_RF_MODE=hackrf ./start_enb.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
source "$PROJECT_ROOT/scripts/cmas_common.sh"

require_root

RF_MODE="${CMAS_RF_MODE:-usrp}"
case "$RF_MODE" in
    usrp|hackrf) ;;
    *) log_cmd err "Unknown RF mode '$RF_MODE'; use 'usrp' or 'hackrf'"; exit 1 ;;
esac

safety_banner

check_srsran || exit 1

if [ "$RF_MODE" = "usrp" ]; then
    log_cmd info "Starting srsENB on USRP B210 (log: $LOG_DIR/cmas_enb.log) ..."
    ( cd "$CONFIG_DIR" && srsenb "$ENB_USRP_CONF" >"$LOG_DIR/cmas_enb.log" 2>&1 & )
    sleep 5
    if ! is_running srsenb; then
        log_cmd err "srsENB failed to start; see $LOG_DIR/cmas_enb.log"
        tail -n 20 "$LOG_DIR/cmas_enb.log" 2>/dev/null || true
        exit 1
    fi
    log_cmd ok "srsENB running on USRP B210 (PID $(pgrep -x srsenb))"
else
    log_cmd info "Starting srsENB with ZMQ output (log: $LOG_DIR/cmas_enb.log) ..."
    ( cd "$CONFIG_DIR" && srsenb "$ENB_HACKRF_CONF" >"$LOG_DIR/cmas_enb.log" 2>&1 & )
    sleep 5
    if ! is_running srsenb; then
        log_cmd err "srsENB failed to start; see $LOG_DIR/cmas_enb.log"
        tail -n 20 "$LOG_DIR/cmas_enb.log" 2>/dev/null || true
        exit 1
    fi
    log_cmd ok "srsENB running with ZMQ output (PID $(pgrep -x srsenb))"
fi
