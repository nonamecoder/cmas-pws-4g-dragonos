#!/bin/bash
#
# scripts/stop_cmas.sh - stop only CMAS-related processes.
#
# Kills srsenb, srsepc, hackrf_transfer and the zmq_to_hackrf_pipe.py bridge.
# Does NOT touch unrelated system services.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/cmas_common.sh"

require_root

log_cmd info "Stopping CMAS/ETWS services ..."

pkill -x hackrf_transfer 2>/dev/null || true
pkill -f "zmq_to_hackrf_pipe.py" 2>/dev/null || true
sleep 1

pkill -x srsenb 2>/dev/null || true
sleep 2
pkill -x srsepc 2>/dev/null || true
sleep 1

# Force any survivors.
pkill -9 -x hackrf_transfer 2>/dev/null || true
pkill -9 -f "zmq_to_hackrf_pipe.py" 2>/dev/null || true
pkill -9 -x srsenb 2>/dev/null || true
pkill -9 -x srsepc 2>/dev/null || true

log_cmd ok "All CMAS services stopped."
