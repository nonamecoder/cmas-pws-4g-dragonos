#!/bin/bash
#
# scripts/start_cmas.sh - start the CMAS/ETWS base station
#
# Usage: start_cmas.sh [usrp|hackrf]
#
# Detects RF mode from the first argument, or defaults to USRP.  For HackRF it
# starts srsENB with the ZMQ config, waits for ZMQ port 2000, then launches the
# HackRF transmit stage (hackrf/hackrf_tx.sh).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/cmas_common.sh"

require_root

RF_MODE="${1:-usrp}"
case "$RF_MODE" in
    usrp|hackrf) ;;
    *) log_cmd err "Unknown RF mode '$RF_MODE'; use 'usrp' or 'hackrf'"; exit 1 ;;
esac

safety_banner

check_srsran || exit 1

# Ensure clean state before starting.
"$STOP_CMAS" >/dev/null 2>&1 || true
sleep 1

# ---------------------------------------------------------------------------
# Network setup for srsEPC SGi tun interface
# ---------------------------------------------------------------------------
IFNAME="$(_cfg_value "$EPC_CONF" sgi_if_name 2>/dev/null || true)"; [ -z "$IFNAME" ] && IFNAME="srs_spgw_sgi"
IFADDR="$(_cfg_value "$EPC_CONF" sgi_if_addr 2>/dev/null || true)"; [ -z "$IFADDR" ] && IFADDR="172.16.0.1"
ip tuntap add name "$IFNAME" mode tun 2>/dev/null || true
ip addr add "${IFADDR}/24" dev "$IFNAME" 2>/dev/null || true
ip link set "$IFNAME" up 2>/dev/null || true
sysctl -w net.ipv4.ip_forward=1 >/dev/null 2>&1 || true

# ---------------------------------------------------------------------------
# Trap Ctrl+C -> stop everything
# ---------------------------------------------------------------------------
cleanup() {
    log_cmd warn "Interrupt caught, stopping CMAS services ..."
    "$STOP_CMAS" >/dev/null 2>&1 || true
    exit 0
}
trap cleanup INT TERM

# ---------------------------------------------------------------------------
# Start EPC
# ---------------------------------------------------------------------------
log_cmd info "Starting srsEPC (log: $LOG_DIR/cmas_epc.log) ..."
( cd "$CONFIG_DIR" && srsepc "$EPC_CONF" >"$LOG_DIR/cmas_epc.log" 2>&1 & )
sleep 3
if ! is_running srsepc; then
    log_cmd err "srsEPC failed to start; see $LOG_DIR/cmas_epc.log"
    tail -n 20 "$LOG_DIR/cmas_epc.log" 2>/dev/null || true
    exit 1
fi
log_cmd ok "srsEPC running (PID $(pgrep -x srsepc))"

# ---------------------------------------------------------------------------
# Start eNB according to RF mode
# ---------------------------------------------------------------------------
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

    log_cmd info "Waiting for srsENB ZMQ port 2000 ..."
    if ! wait_port 2000 20; then
        log_cmd err "srsENB did not bind ZMQ port 2000; see $LOG_DIR/cmas_enb.log"
        tail -n 20 "$LOG_DIR/cmas_enb.log" 2>/dev/null || true
        "$STOP_CMAS" >/dev/null 2>&1 || true
        exit 1
    fi
    log_cmd ok "srsENB ZMQ port 2000 ready"

    log_cmd info "Starting HackRF transmit stage (log: $LOG_DIR/cmas_hackrf.log) ..."
    setsid "$HACKRF_TX" >"$LOG_DIR/cmas_hackrf.log" 2>&1 &
    sleep 3
    if ! is_running hackrf_transfer; then
        log_cmd err "HackRF transmit stage failed; see $LOG_DIR/cmas_hackrf.log"
        tail -n 20 "$LOG_DIR/cmas_hackrf.log" 2>/dev/null || true
        "$STOP_CMAS" >/dev/null 2>&1 || true
        exit 1
    fi
    log_cmd ok "HackRF transmitting (PID $(pgrep -x hackrf_transfer))"
fi

log_cmd ok "CMAS base station is running in $RF_MODE mode."
log_cmd info "Monitor: tail -f $LOG_DIR/cmas_enb.log"

# Keep script alive so Ctrl+C triggers the cleanup trap.
while true; do sleep 1; done
