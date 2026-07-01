#!/bin/bash
#
# start_epc.sh - start just the srsEPC core network
#
# This helper starts srsEPC with the project EPC config and sets up the SGi
# tun interface. Run as root.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
source "$PROJECT_ROOT/scripts/cmas_common.sh"

require_root

IFNAME="$(_cfg_value "$EPC_CONF" sgi_if_name 2>/dev/null || true)"; [ -z "$IFNAME" ] && IFNAME="srs_spgw_sgi"
IFADDR="$(_cfg_value "$EPC_CONF" sgi_if_addr 2>/dev/null || true)"; [ -z "$IFADDR" ] && IFADDR="172.16.0.1"
ip tuntap add name "$IFNAME" mode tun 2>/dev/null || true
ip addr add "${IFADDR}/24" dev "$IFNAME" 2>/dev/null || true
ip link set "$IFNAME" up 2>/dev/null || true
sysctl -w net.ipv4.ip_forward=1 >/dev/null 2>&1 || true

log_cmd info "Starting srsEPC (log: $LOG_DIR/cmas_epc.log) ..."
( cd "$CONFIG_DIR" && srsepc "$EPC_CONF" >"$LOG_DIR/cmas_epc.log" 2>&1 & )
sleep 3
if ! is_running srsepc; then
    log_cmd err "srsEPC failed to start; see $LOG_DIR/cmas_epc.log"
    tail -n 20 "$LOG_DIR/cmas_epc.log" 2>/dev/null || true
    exit 1
fi
log_cmd ok "srsEPC running (PID $(pgrep -x srsepc))"
