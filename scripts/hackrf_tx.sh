#!/bin/bash
#
# hackrf_tx.sh - standalone HackRF ZMQ transmission script for DragonOS
#
# Usage: sudo hackrf_tx.sh [options]
#
# Options:
#   -f, --freq FREQ_MHZ   TX frequency in MHz (default: EARFCN 650 -> 1935.0)
#   -e, --earfcn EARFCN   Use a specific EARFCN and compute its DL frequency
#   -g, --gain GAIN       HackRF TX VGA gain 0-47 (default: 47)
#   -d, --duration SECS   Seconds to transmit, 0 = continuous (default: 0)
#   -m, --message TEXT    Override CMAS message text
#   -i, --msg-id ID       Override CMAS message_id (e.g. 0x1113)
#   --no-amp              Disable the HackRF RF amplifier
#   -h, --help            Show this help
#
# This script uses the system srsENB with the ZMQ RF driver and pipes the
# resulting I/Q through the provided zmq_to_hackrf_pipe.py bridge into
# hackrf_transfer.  It relies on the existing system srsRAN install and does
# not rebuild srsRAN.

set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
source "$PROJECT_ROOT/scripts/cmas_common.sh"

ensure_root "$@"

# Defaults.
EARFCN="$DEFAULT_EARFCN"
FREQ_MHZ=""
GAIN="$HACKRF_TX_GAIN"
DURATION=0
AMP=1
MSG=""
MSG_ID=""

usage() {
    sed -n '2,25p' "$0"
    exit 0
}

while [ $# -gt 0 ]; do
    case "$1" in
        -f|--freq)       FREQ_MHZ="$2"; shift 2 ;;
        -e|--earfcn)     EARFCN="$2"; shift 2 ;;
        -g|--gain)       GAIN="$2"; shift 2 ;;
        -d|--duration)   DURATION="$2"; shift 2 ;;
        -m|--message)    MSG="$2"; shift 2 ;;
        -i|--msg-id)     MSG_ID="$2"; shift 2 ;;
        --no-amp)        AMP=0; shift ;;
        -h|--help)       usage ;;
        *) cmas_err "Unknown option: $1"; exit 1 ;;
    esac
done

[ "$GAIN" -gt 47 ] 2>/dev/null && { cmas_warn "Clamping TX gain to 47 dB"; GAIN=47; }
[ -n "$MSG" ] && set_msg "$MSG"
[ -n "$MSG_ID" ] && set_msg_id "$MSG_ID"

cmas_safety_banner

# Compute final TX frequency.
if [ -n "$FREQ_MHZ" ]; then
    FREQ_HZ="$(awk -v m="$FREQ_MHZ" 'BEGIN{printf "%d", m*1000000}')"
else
    FREQ_HZ="$(earfcn_dl_hz "$EARFCN")"
    FREQ_MHZ="$(earfcn_dl_mhz "$EARFCN")"
fi

if [ -z "$FREQ_HZ" ] || [ -z "$FREQ_MHZ" ]; then
    cmas_err "Could not determine TX frequency for EARFCN $EARFCN."
    exit 1
fi

# Ensure we start from a clean state.
stop_all >/dev/null 2>&1
sleep 1

cmas_info "Transmitting via HackRF: ${FREQ_MHZ} MHz, gain ${GAIN} dB, amp ${AMP}"
cmas_info "Using config: $(active_enb_conf hackrf)"

setup_network
start_epc || exit 1
start_enb_hackrf || exit 1

if [ "$DURATION" -gt 0 ]; then
    cmas_info "Transmitting for $DURATION seconds ..."
    sleep "$DURATION"
    stop_all
else
    cmas_info "Transmitting continuously.  Press Ctrl+C to stop."
    while true; do sleep 1; done
fi
