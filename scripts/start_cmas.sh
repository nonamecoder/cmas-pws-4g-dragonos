#!/bin/bash
#
# scripts/start_cmas.sh - start the CMAS/ETWS base station
#
# Usage: start_cmas.sh [usrp|hackrf] [-y|--yes]
#        (--usrp / --hackrf also accepted)
#
# Starts srsEPC, then srsENB with the USRP config (default) or the ZMQ config.
# For HackRF it additionally waits for the ZMQ tx_port (parsed from
# enb_hackrf.conf device_args, default 2000) and launches the HackRF transmit
# stage (hackrf/hackrf_tx.sh) with EARFCN exported so the TX carrier follows
# the configured dl_earfcn. All services run in the background; this script
# returns once they are up. Stop them with stop_cmas.sh.
#
# If no HackRF device is attached, hackrf mode does NOT fail: the TX stage is
# skipped and srsEPC+srsENB keep running as a ZMQ-only software cell (nothing
# radiates; exit 0). If a HackRF IS attached but the TX stage fails anyway,
# the cell is torn down and the script exits 1 as before.
#
# Before any RF start the user must pass a typed confirmation gate (type YES
# on a TTY). Bypass it with -y/--yes or CMAS_ASSUME_CAGE=1 in the environment
# (intended for automation); non-interactive runs without a bypass are
# refused.
#
# Pids of the processes started here are recorded in /tmp/cmas4g_*.pid so
# stop_cmas.sh can kill exactly what was started.
#
# Environment:
#   CMAS_ASSUME_CAGE=1     skip the typed RF confirmation gate
#   CMAS_CLOCK=internal|external|gpsdo
#                          rewrite the clock_source in enb_usrp.conf
#                          device_args before starting (usrp mode only)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/cmas_common.sh"

usage() {
    cat <<EOF
Usage: $(basename "$0") [usrp|hackrf] [-y|--yes]

Start srsEPC + srsENB with the SIB12 CMAS config (default RF mode: usrp;
hackrf uses the ZMQ profile and launches the HackRF TX stage).

Options:
  usrp | hackrf   RF mode (default: usrp)
  -y, --yes       skip the typed 'Type YES to transmit' confirmation gate
                  (same effect as CMAS_ASSUME_CAGE=1 in the environment)
  -h, --help      show this help and exit

Environment:
  CMAS_ASSUME_CAGE=1      skip the RF confirmation gate (automation)
  CMAS_CLOCK=internal|external|gpsdo
                          rewrite clock_source in enb_usrp.conf first
EOF
}

RF_MODE=""
ASSUME_YES=0
for arg in "$@"; do
    case "$arg" in
        -h|--help) usage; exit 0 ;;
        -y|--yes) ASSUME_YES=1 ;;
        --usrp|--hackrf) RF_MODE="${arg#--}" ;;
        usrp|hackrf)
            if [ -n "$RF_MODE" ] && [ "$RF_MODE" != "$arg" ]; then
                log_cmd err "Conflicting RF modes '$RF_MODE' and '$arg'"; exit 1
            fi
            RF_MODE="$arg"
            ;;
        *) log_cmd err "Unknown argument '$arg' (try --help)"; exit 1 ;;
    esac
done
# Default to the persisted RF mode (set by cmas4g-menu or a previous run), fall
# back to usrp if nothing has been persisted.
if [ -z "$RF_MODE" ]; then
    if [ -f "$CMAS4G_RF_MODE_FILE" ]; then
        RF_MODE="$(cat "$CMAS4G_RF_MODE_FILE" 2>/dev/null)"
    fi
    case "$RF_MODE" in usrp|hackrf) ;; *) RF_MODE="usrp" ;; esac
fi

require_root

safety_banner

# Typed confirmation gate: no RF leaves this box without an explicit YES
# (or an explicit -y / CMAS_ASSUME_CAGE=1 bypass).
confirm_transmit "$ASSUME_YES" || exit 1

check_srsran || exit 1

# Optional clock-source override for the USRP path: rewrite device_args in
# enb_usrp.conf before the eNB starts (harmless no-op value 'internal'
# strips any clock_source token back to the device default).
if [ -n "${CMAS_CLOCK:-}" ]; then
    if [ "$RF_MODE" = "usrp" ]; then
        set_clock "$CMAS_CLOCK" || exit 1
        log_cmd info "CMAS_CLOCK=$CMAS_CLOCK -> device_args = $(_cfg_value "$ENB_USRP_CONF" device_args)"
    else
        log_cmd warn "CMAS_CLOCK is set but mode is '$RF_MODE'; clock_source only applies to the USRP config - ignored."
    fi
fi

# Every broadcast gets a fresh serial update number so handsets treat the
# alert as new (TS 23.041 §9.4.1.2.1) instead of suppressing it as a repeat.
_msgid="$(get_msg_id)"
if _serial="$(serial_next "$_msgid" 2>/dev/null)"; then
    set_serial "$_serial"
    log_cmd info "Serial number bumped to $_serial for $(cmas_type_name "$_msgid")."
else
    log_cmd warn "Unknown message_id '$_msgid'; serial_num left unchanged."
fi

# PRACH offset must match the cell bandwidth to avoid PUCCH collision.
# Pick a safe offset based on the actual n_prb in the active eNB config.
_n_prb_cfg="$ENB_HACKRF_CONF"
[ "$RF_MODE" = "usrp" ] && _n_prb_cfg="$ENB_USRP_CONF"
_n_prb="$(_cfg_value "$_n_prb_cfg" n_prb 2>/dev/null || true)"
case "$_n_prb" in
    6)  _prach_off=0 ;;
    15) _prach_off=8 ;;
    25) _prach_off=10 ;;
    50) _prach_off=10 ;;
    *)  _prach_off=0 ;;
esac
set_prach_freq_offset "$_prach_off"
log_cmd info "n_prb=$_n_prb -> prach_freq_offset=$_prach_off"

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
# Start EPC
# ---------------------------------------------------------------------------
log_cmd info "Starting srsEPC (log: $LOG_DIR/cmas_epc.log) ..."
( cd "$CONFIG_DIR" && srsepc "$EPC_CONF" >"$LOG_DIR/cmas_epc.log" 2>&1 & echo $! > "$CMAS4G_PID_EPC" )
sleep 3
if ! is_running srsepc; then
    log_cmd err "srsEPC failed to start; see $LOG_DIR/cmas_epc.log"
    tail -n 20 "$LOG_DIR/cmas_epc.log" 2>/dev/null || true
    rm -f "$CMAS4G_PID_EPC"
    exit 1
fi
log_cmd ok "srsEPC running (PID $(cat "$CMAS4G_PID_EPC" 2>/dev/null || pgrep -x srsepc))"

# ---------------------------------------------------------------------------
# Start eNB according to RF mode
# ---------------------------------------------------------------------------
if [ "$RF_MODE" = "usrp" ]; then
    log_cmd info "Starting srsENB on USRP B210 (log: $LOG_DIR/cmas_enb.log) ..."
    ( cd "$CONFIG_DIR" && srsenb "$ENB_USRP_CONF" >"$LOG_DIR/cmas_enb.log" 2>&1 & echo $! > "$CMAS4G_PID_ENB" )
    sleep 5
    if ! is_running srsenb; then
        log_cmd err "srsENB failed to start; see $LOG_DIR/cmas_enb.log"
        tail -n 20 "$LOG_DIR/cmas_enb.log" 2>/dev/null || true
        rm -f "$CMAS4G_PID_ENB"
        "$STOP_CMAS" >/dev/null 2>&1 || true
        exit 1
    fi
    log_cmd ok "srsENB running on USRP B210 (PID $(cat "$CMAS4G_PID_ENB" 2>/dev/null || pgrep -x srsenb))"

else
    # ZMQ tx_port comes from device_args in enb_hackrf.conf
    # (tx_port=tcp://<host>:<port>,...); fall back to the project default 2000.
    # NB: _cfg_value cannot be used here - it strips '//' as a comment and
    # would mangle the tcp:// URI, so parse the raw device_args line.
    ZMQ_URI="$(grep -E '^[[:space:]]*device_args[[:space:]]*=' "$ENB_HACKRF_CONF" 2>/dev/null \
        | grep -oE 'tx_port=tcp://[^,[:space:]"]+' | head -n1 | cut -d= -f2- || true)"
    ZMQ_PORT="${ZMQ_URI##*:}"
    case "$ZMQ_PORT" in ''|*[!0-9]*) ZMQ_PORT="2000"; ZMQ_URI="" ;; esac

    log_cmd info "Starting srsENB with ZMQ output (log: $LOG_DIR/cmas_enb.log) ..."
    ( cd "$CONFIG_DIR" && srsenb "$ENB_HACKRF_CONF" >"$LOG_DIR/cmas_enb.log" 2>&1 & echo $! > "$CMAS4G_PID_ENB" )

    log_cmd info "Waiting for srsENB ZMQ port $ZMQ_PORT ..."
    if ! wait_port "$ZMQ_PORT" 20; then
        log_cmd err "srsENB did not bind ZMQ port $ZMQ_PORT; see $LOG_DIR/cmas_enb.log"
        tail -n 20 "$LOG_DIR/cmas_enb.log" 2>/dev/null || true
        rm -f "$CMAS4G_PID_ENB"
        "$STOP_CMAS" >/dev/null 2>&1 || true
        exit 1
    fi
    log_cmd ok "srsENB ZMQ port $ZMQ_PORT ready"

    # Hand the TX stage the configured downlink EARFCN (and the ZMQ URI we
    # just waited on) so a band switch actually moves the HackRF carrier;
    # hackrf/hackrf_tx.sh maps EARFCN -> Hz itself.
    EARFCN="$(_cfg_value "$ENB_HACKRF_CONF" dl_earfcn 2>/dev/null || true)"
    case "$EARFCN" in ''|*[!0-9]*) EARFCN="650" ;; esac   # project default
    export EARFCN
    [ -n "$ZMQ_URI" ] && export ZMQ_TX_PORT="$ZMQ_URI"

    log_cmd info "Starting HackRF transmit stage on $(earfcn_label "$EARFCN") (log: $LOG_DIR/cmas_hackrf.log) ..."
    setsid "$HACKRF_TX" >"$LOG_DIR/cmas_hackrf.log" 2>&1 &
    sleep 3
    if ! is_running hackrf_transfer; then
        if ! hackrf_present; then
            # No HackRF attached: keep the healthy ZMQ cell up as a pure
            # software cell. Nothing radiates; the baseband stream is still
            # available on the ZMQ tx_port for tests and .bin captures.
            log_cmd warn "No HackRF detected - continuing in ZMQ-only software mode."
            log_cmd warn "Nothing will radiate; use the tests (cmas4g-test) or the bridge capture (menu option 12) directly."
        else
            # A device IS present but the TX stage failed for another reason:
            # keep the historical behaviour and tear the cell down.
            log_cmd err "HackRF transmit stage failed; see $LOG_DIR/cmas_hackrf.log"
            tail -n 20 "$LOG_DIR/cmas_hackrf.log" 2>/dev/null || true
            "$STOP_CMAS" >/dev/null 2>&1 || true
            exit 1
        fi
    else
        pgrep -x hackrf_transfer | head -n 1 > "$CMAS4G_PID_HACKRF"
        log_cmd ok "HackRF transmitting (PID $(cat "$CMAS4G_PID_HACKRF"))"
    fi
fi

log_cmd ok "CMAS base station is running in $RF_MODE mode."
log_cmd info "Monitor: tail -f $LOG_DIR/cmas_enb.log"
log_cmd info "Stop:    sudo cmas4g-stop"
