#!/bin/bash
# scripts/cmas_common.sh - shared library for cmas-pws-4g-dragonos
#
# Sources once; defines paths, colours, config getters/setters, helpers and
# small assertions used by start_cmas.sh, stop_cmas.sh, verify_cmas.sh,
# update_alert.sh and bin/cmas-menu.
#
# This add-on uses the EXISTING system srsRAN in /usr/local/bin and NEVER
# modifies /usr/src/srsRAN_4G, /usr/local/bin/srs*, /usr/local/lib/libsrsran_*
# or /etc/srsran/.

[ -n "${_CMAS_COMMON_SOURCED:-}" ] && return 0
_CMAS_COMMON_SOURCED=1

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------
PROJECT_ROOT="/usr/src/cmas-pws-4g-dragonos"
CONFIG_DIR="$PROJECT_ROOT/config"
HACKRF_DIR="$PROJECT_ROOT/hackrf"
LOG_DIR="/tmp"

ENB_USRP_CONF="$CONFIG_DIR/enb_usrp.conf"
ENB_HACKRF_CONF="$CONFIG_DIR/enb_hackrf.conf"
SIB_CONF="$CONFIG_DIR/sib.conf"
EPC_CONF="$CONFIG_DIR/epc.conf"
USER_DB="$CONFIG_DIR/user_db.csv"
RR_CONF="$CONFIG_DIR/rr.conf"

START_CMAS="$PROJECT_ROOT/scripts/start_cmas.sh"
STOP_CMAS="$PROJECT_ROOT/scripts/stop_cmas.sh"
VERIFY_CMAS="$PROJECT_ROOT/scripts/verify_cmas.sh"
UPDATE_ALERT="$PROJECT_ROOT/scripts/update_alert.sh"
SWITCH_BAND="$PROJECT_ROOT/scripts/switch_band.sh"
HACKRF_TX="$HACKRF_DIR/hackrf_tx.sh"

# ---------------------------------------------------------------------------
# Colours
# ---------------------------------------------------------------------------
if [ -t 1 ]; then
    RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
    BLUE='\033[0;34m'; CYAN='\033[0;36m'; NC='\033[0m'
else
    RED=''; GREEN=''; YELLOW=''; BLUE=''; CYAN=''; NC=''
fi

# ---------------------------------------------------------------------------
# Logging helper
# ---------------------------------------------------------------------------
log_cmd() {
    local level="$1"; shift
    case "$level" in
        ok)  printf "%b\n" "${GREEN}[\u2713]${NC} $*" ;;
        warn) printf "%b\n" "${YELLOW}[!]${NC} $*" ;;
        err) printf "%b\n" "${RED}[\u2717]${NC} $*" >&2 ;;
        *) printf "%b\n" "${CYAN}[*]${NC} $*" ;;
    esac
}

# ---------------------------------------------------------------------------
# Root / preflight
# ---------------------------------------------------------------------------
require_root() {
    if [ "$(id -u)" -ne 0 ]; then
        log_cmd err "This command must run as root. Try: sudo $0"
        exit 1
    fi
}

have_cmd() { command -v "$1" >/dev/null 2>&1; }

check_srsran() {
    if [ ! -x "/usr/local/bin/srsenb" ] || [ ! -x "/usr/local/bin/srsepc" ]; then
        log_cmd err "System srsRAN not found (expected /usr/local/bin/srsenb and srsepc)."
        return 1
    fi
    return 0
}

check_zeromq() {
    local ok=0
    if [ -x "/usr/local/bin/srsenb" ] && /usr/local/bin/srsenb --version 2>&1 | grep -q 'libsrsran_rf_zmq'; then
        ok=1
    elif have_cmd ldconfig && ldconfig -p 2>/dev/null | grep -q 'libsrsran_rf_zmq'; then
        ok=1
    elif ls /usr/local/lib/libsrsran_rf_zmq.so* >/dev/null 2>&1; then
        ok=1
    fi
    [ "$ok" -eq 1 ]
}

# ---------------------------------------------------------------------------
# Config parsing helpers (match this project's config formats)
# ---------------------------------------------------------------------------
# Value of first uncommented "key = value" in file. Strips trailing ';',
# inline '//" or '#' comments, leading/trailing spaces and surrounding quotes.
_cfg_value() {
    local file="$1" key="$2"
    [ -f "$file" ] || return 1
    grep -E "^[[:space:]]*${key}[[:space:]]*=" "$file" 2>/dev/null \
        | grep -vE '^[[:space:]]*(#|//)' \
        | head -1 \
        | awk -v k="$key" '{
            regex = "^[[:space:]]*" k "[[:space:]]*=[[:space:]]*"
            sub(regex, "", $0)
            sub(/[[:space:]]*;[[:space:]]*$/, "", $0)
            sub(/[[:space:]]*#.*/, "", $0)
            sub(/[[:space:]]*\/\/.*/, "", $0)
            sub(/^[[:space:]]*"/, "", $0)
            sub(/"[[:space:]]*$/, "", $0)
            sub(/[[:space:]]+$/, "", $0)
            print
        }'
}

# Pick the file that holds the active dl_earfcn (prefer explicit enb_* files).
_earfcn_file() {
    [ -f "$ENB_USRP_CONF" ] && { echo "$ENB_USRP_CONF"; return; }
    [ -f "$ENB_HACKRF_CONF" ] && { echo "$ENB_HACKRF_CONF"; return; }
    [ -f "$CONFIG_DIR/enb.conf" ] && { echo "$CONFIG_DIR/enb.conf"; return; }
    return 1
}

get_msg()      { _cfg_value "$SIB_CONF" warning_message; }
get_msg_id()   { _cfg_value "$SIB_CONF" message_id; }
get_earfcn()   { _cfg_value "$(_earfcn_file)" dl_earfcn; }
get_mcc()      { _cfg_value "$EPC_CONF" mcc; }
get_mnc()      { _cfg_value "$EPC_CONF" mnc; }
get_tx_gain()  { _cfg_value "$ENB_USRP_CONF" tx_gain; }

set_msg() {
    local msg="$1"
    local esc; esc=$(printf '%s' "$msg" | sed -e 's/[\\&|]/\\&/g')
    sed -i -E "s|^[[:space:]]*warning_message[[:space:]]*=[[:space:]]*\".*\"[[:space:]]*;|warning_message = \"${esc}\";|" "$SIB_CONF"
}

set_msg_id() {
    local id="$1"
    sed -i -E "s|^[[:space:]]*message_id[[:space:]]*=[[:space:]]*[^;]+;|message_id = ${id};|" "$SIB_CONF"
}

set_earfcn() {
    local val="$1"
    local f
    for f in "$ENB_USRP_CONF" "$ENB_HACKRF_CONF" "$CONFIG_DIR/enb.conf" "$RR_CONF"; do
        [ -f "$f" ] || continue
        if grep -qE '^[[:space:]]*dl_earfcn[[:space:]]*=' "$f"; then
            sed -i -E "s/^([[:space:]]*dl_earfcn[[:space:]]*=[[:space:]]*)[0-9]+/\1${val}/" "$f"
        fi
    done
}

set_plmn() {
    local mcc="$1" mnc="$2"
    local f
    for f in "$ENB_USRP_CONF" "$ENB_HACKRF_CONF" "$CONFIG_DIR/enb.conf" "$EPC_CONF"; do
        [ -f "$f" ] || continue
        sed -i -E "s/^([[:space:]]*mcc[[:space:]]*=[[:space:]]*)[0-9]+/\1${mcc}/" "$f"
        sed -i -E "s/^([[:space:]]*mnc[[:space:]]*=[[:space:]]*)[0-9]+/\1${mnc}/" "$f"
    done
}

# ---------------------------------------------------------------------------
# CMAS enable / disable (SIB12 scheduling)
# ---------------------------------------------------------------------------
cmas_enabled() {
    grep -E 'si_mapping_info' "$SIB_CONF" 2>/dev/null | grep -qE '(^|[^0-9])12([^0-9]|$)'
}

cmas_enable() {
    sed -i -E 's/(si_mapping_info[[:space:]]*=[[:space:]]*\[)[^\]]*(\])/[ 12 ]/' "$SIB_CONF"
}

cmas_disable() {
    sed -i -E 's/(si_mapping_info[[:space:]]*=[[:space:]]*\[)[^\]]*(\])/[ ]/' "$SIB_CONF"
}

# ---------------------------------------------------------------------------
# Process helpers
# ---------------------------------------------------------------------------
is_running() { pgrep -x "$1" >/dev/null 2>&1; }

ensure_process_stopped() {
    local proc="$1"
    if is_running "$proc"; then
        log_cmd warn "$proc still running, stopping ..."
        pkill -x "$proc" 2>/dev/null || true
        sleep 1
        if is_running "$proc"; then
            pkill -9 -x "$proc" 2>/dev/null || true
        fi
    fi
}

# Wait for a TCP port to be listening (uses ss or netstat).
wait_port() {
    local port="$1" timeout="${2:-15}"
    local i
    for ((i=0; i<timeout; i++)); do
        ss -tlnH 2>/dev/null | grep -q ":${port}[[:space:]]" && return 0
        sleep 1
    done
    return 1
}

# ---------------------------------------------------------------------------
# Safety banner
# ---------------------------------------------------------------------------
safety_banner() {
    printf "%b\n" "${YELLOW}+-----------------------------------------------------------+${NC}"
    printf "%b\n" "${YELLOW}|  WARNING: broadcasts REAL CMAS emergency alerts.          |${NC}"
    printf "%b\n" "${YELLOW}|  Transmit ONLY inside a Faraday cage, with authorization. |${NC}"
    printf "%b\n" "${YELLOW}|  Unauthorized cellular transmission is illegal.           |${NC}"
    printf "%b\n" "${YELLOW}+-----------------------------------------------------------+${NC}"
}

# ---------------------------------------------------------------------------
# Project defaults
# ---------------------------------------------------------------------------
DEFAULT_EARFCN="650"
HACKRF_TX_GAIN="47"

# ---------------------------------------------------------------------------
# EARFCN -> band/frequency mapping (3GPP TS 36.101 subset)
# ---------------------------------------------------------------------------
earfcn_dl_hz() {
    local mhz
    mhz="$(earfcn_dl_mhz "$1")" || return 1
    awk -v m="$mhz" 'BEGIN{printf "%.0f", m*1e6}'
}

_earfcn_row() {
    local e="$1"
    [ -z "$e" ] && return 1
    case "$e" in *[!0-9]*) return 1 ;; esac
    local table="\
1 0 599 2110 0
2 600 1199 1930 600
3 1200 1949 1805 1200
4 1950 2399 2110 1950
5 2400 2649 869 2400
7 2750 3449 2620 2750
8 3450 3799 925 3450
12 5010 5179 729 5010
13 5180 5279 746 5180
14 5280 5379 758 5280
20 6150 6449 791 6150
28 9210 9659 758 9210
66 66436 67335 2110 66436"
    local bd lo hi fl no
    while read -r bd lo hi fl no; do
        [ -n "$bd" ] || continue
        if [ "$e" -ge "$lo" ] && [ "$e" -le "$hi" ]; then
            echo "$bd $fl $no"; return 0
        fi
    done <<EOF
$table
EOF
    return 1
}

earfcn_band() {
    local row; row="$(_earfcn_row "$1")" || { echo ""; return 1; }
    echo "$row" | awk '{print $1}'
}

earfcn_dl_mhz() {
    local row fl no
    row="$(_earfcn_row "$1")" || { echo ""; return 1; }
    fl="$(echo "$row" | awk '{print $2}')"
    no="$(echo "$row" | awk '{print $3}')"
    awk -v fl="$fl" -v no="$no" -v e="$1" 'BEGIN{printf "%.1f", fl + 0.1*(e-no)}'
}

earfcn_label() {
    local bd mhz
    bd="$(earfcn_band "$1")"; mhz="$(earfcn_dl_mhz "$1")"
    if [ -n "$bd" ]; then echo "Band ${bd} (${mhz} MHz)"; else echo "Unknown"; fi
}

# ---------------------------------------------------------------------------
# CMAS type label
# ---------------------------------------------------------------------------
cmas_type_name() {
    case "$1" in
        0x1112|4369) echo "Presidential Alert" ;;
        0x1113|4370) echo "Extreme Threat" ;;
        0x1114|4371) echo "Severe Threat" ;;
        0x1115|4372) echo "AMBER Alert" ;;
        0x1116|4373) echo "RMT Test" ;;
        0x1117|4374) echo "Exercise Alert" ;;
        0x1118|4375) echo "Operator Test" ;;
        *) echo "Unknown" ;;
    esac
}
