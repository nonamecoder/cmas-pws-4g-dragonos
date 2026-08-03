#!/bin/bash
# scripts/cmas_common.sh - shared library for cmas-pws-4g-dragonos
#
# Sources once; defines paths, colours, config getters/setters, helpers and
# small assertions used by start_cmas.sh, stop_cmas.sh, verify_cmas.sh,
# update_alert.sh and bin/cmas4g-menu.
#
# This add-on uses the EXISTING system srsRAN (resolved via PATH: /usr/bin on
# the DragonOS deb layout, /usr/local/bin on source builds) and NEVER modifies
# /usr/src/srsRAN_4G, the installed srs* binaries, libsrsran_* or /etc/srsran/.

[ -n "${_CMAS_COMMON_SOURCED:-}" ] && return 0
_CMAS_COMMON_SOURCED=1

# ---------------------------------------------------------------------------
# Paths (portable: derive project root from this script's location)
# ---------------------------------------------------------------------------
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG_DIR="$PROJECT_ROOT/config"
HACKRF_DIR="$PROJECT_ROOT/hackrf"
LOG_DIR="/tmp"

ENB_USRP_CONF="$CONFIG_DIR/enb_usrp.conf"
ENB_HACKRF_CONF="$CONFIG_DIR/enb_hackrf.conf"
SIB_CONF="$CONFIG_DIR/sib.conf"
EPC_CONF="$CONFIG_DIR/epc.conf"
# Use the stock srsRAN user database; do NOT ship credentials in the repo.
USER_DB="$(_cfg_value "$EPC_CONF" db_file 2>/dev/null || true)"
[ -z "$USER_DB" ] && USER_DB="/etc/srsran/user_db.csv"
RR_CONF="$CONFIG_DIR/rr.conf"

START_CMAS="$PROJECT_ROOT/scripts/start_cmas.sh"
STOP_CMAS="$PROJECT_ROOT/scripts/stop_cmas.sh"
VERIFY_CMAS="$PROJECT_ROOT/scripts/verify_cmas.sh"
HACKRF_TX="$HACKRF_DIR/hackrf_tx.sh"

# Pidfiles written by start_cmas.sh and honoured by stop_cmas.sh (see those
# scripts). One pid per file: the epc / enb / hackrf_transfer processes the
# LAST start launched. Overridable for tests.
CMAS4G_PID_EPC="${CMAS4G_PID_EPC:-/tmp/cmas4g_epc.pid}"
CMAS4G_PID_ENB="${CMAS4G_PID_ENB:-/tmp/cmas4g_enb.pid}"
CMAS4G_PID_HACKRF="${CMAS4G_PID_HACKRF:-/tmp/cmas4g_hackrf.pid}"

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
    if ! have_cmd srsenb || ! have_cmd srsepc; then
        log_cmd err "System srsRAN not found (srsenb and srsepc must be on PATH)."
        return 1
    fi
    return 0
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
get_serial()   { _cfg_value "$SIB_CONF" serial_num; }
get_earfcn()   { _cfg_value "$(_earfcn_file)" dl_earfcn; }
get_mcc()      { _cfg_value "$EPC_CONF" mcc; }
get_mnc()      { _cfg_value "$EPC_CONF" mnc; }
get_tx_gain()  { _cfg_value "$ENB_USRP_CONF" tx_gain; }

set_msg() {
    local msg="$1"
    local esc; esc=$(printf '%s' "$msg" | sed -e 's/[\\&|"]/\\&/g')
    sed -i -E "s|^[[:space:]]*warning_message[[:space:]]*=[[:space:]]*\".*\"[[:space:]]*;|warning_message = \"${esc}\";|" "$SIB_CONF"
}

# ---------------------------------------------------------------------------
# Alert-message validation (hard reject; used by cmas4g-menu.sh change_message
# and update_alert.sh BEFORE set_msg is ever called)
#
# The GSM-7 rule is deliberately identical to the one tests/test_config.sh
# enforces on warning_message, so a message the setters accept can never fail
# the static suite afterwards: ASCII printable (space..~) MINUS the bracket
# family [ ] { } \ ~ ^ | ` (GSM 03.38 extension-set chars, which would cost
# two septets). Non-ASCII bytes (é, ü, ö, €, ...) are rejected.
# ---------------------------------------------------------------------------
gsm7_safe() {
    local msg="$1"
    ! LC_ALL=C grep -q '[^ -~]' <<<"$msg" \
        && ! grep -qF -e '[' -e ']' -e '{' -e '}' -e '\' -e '~' -e '^' -e '|' -e '`' <<<"$msg"
}

# First character of $1 that gsm7_safe rejects (for error messages). Empty
# output when the message is fine.
gsm7_first_bad_char() {
    local msg="$1" i c
    for ((i=0; i<${#msg}; i++)); do
        c="${msg:i:1}"
        if ! gsm7_safe "$c"; then
            printf '%s' "$c"
            return 0
        fi
    done
    return 1
}

# validate_alert_msg MSG -> 0 when MSG may be written to sib.conf; prints an
# error naming the problem and returns 1 otherwise. Hard limits: 93 chars
# (single-segment GSM-7 SIB12) and the GSM-7 alphabet rule above.
validate_alert_msg() {
    local msg="$1" bad
    if [ "${#msg}" -gt 93 ]; then
        log_cmd err "Message rejected: ${#msg} chars exceeds the 93-char single-segment GSM-7 SIB12 limit; not saved."
        return 1
    fi
    if ! gsm7_safe "$msg"; then
        bad="$(gsm7_first_bad_char "$msg")"
        log_cmd err "Message rejected: character '$bad' is outside the GSM-7 basic alphabet; not saved."
        return 1
    fi
    return 0
}

set_msg_id() {
    local id="$1"
    sed -i -E "s|^[[:space:]]*message_id[[:space:]]*=[[:space:]]*[^;]+;|message_id = ${id};|" "$SIB_CONF"
}

# set_prach_freq_offset VALUE
# Rewrites prach_freq_offset in sib.conf. The value must fit into the cell
# bandwidth: usrp mode uses 50 PRB so offset 10 clears PUCCH; hackrf mode uses
# 6 PRB so offset 0 is required.
set_prach_freq_offset() {
    local off="$1"
    sed -i -E "s|^[[:space:]]*prach_freq_offset[[:space:]]*=[[:space:]]*[^;]+;|prach_freq_offset = ${off};|" "$SIB_CONF"
}

# ---------------------------------------------------------------------------
# USRP clock source (device_args in enb_usrp.conf)
# ---------------------------------------------------------------------------
# get_clock -> internal|external|gpsdo, derived from device_args (no
# clock_source token means the UHD default: internal).
get_clock() {
    local args
    args="$(_cfg_value "$ENB_USRP_CONF" device_args 2>/dev/null)"
    case ",$args," in
        *,clock_source=external,*) echo "external" ;;
        *,clock_source=gpsdo,*)    echo "gpsdo" ;;
        *)                         echo "internal" ;;
    esac
}

# set_clock internal|external|gpsdo
# Rewrites the device_args line in enb_usrp.conf, preserving every other
# token (serial=..., num_recv_frames=...). 'internal' strips clock_source
# (device default); external/gpsdo set clock_source=<mode>.
set_clock() {
    local clock="$1"
    case "$clock" in
        internal|external|gpsdo) ;;
        *) log_cmd err "Unknown clock source '$clock' (use internal, external or gpsdo)"; return 1 ;;
    esac
    [ -f "$ENB_USRP_CONF" ] || { log_cmd err "enb_usrp.conf not found ($ENB_USRP_CONF)"; return 1; }
    local cur new esc
    cur="$(_cfg_value "$ENB_USRP_CONF" device_args 2>/dev/null)"
    [ -z "$cur" ] && cur="type=b200"
    # Drop any existing clock_source=<word> token (leading/trailing comma safe).
    new="$(printf '%s' "$cur" | sed -E 's/,?clock_source=[A-Za-z0-9_]+//g; s/^,//; s/,$//')"
    [ -z "$new" ] && new="type=b200"
    [ "$clock" != "internal" ] && new="${new},clock_source=${clock}"
    esc="$(printf '%s' "$new" | sed -e 's/[\\&|]/\\&/g')"
    sed -i -E "s|^[[:space:]]*device_args[[:space:]]*=.*|device_args = ${esc}|" "$ENB_USRP_CONF"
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

# Enable SIB12 scheduling: if no si_mapping_info lists 12, set the LAST
# si_mapping_info entry (the SIB12 slot in this project's sib.conf) to [ 12 ].
# Other entries (e.g. [ 3 ] for SIB3) are left untouched.
cmas_enable() {
    cmas_enabled && return 0
    [ -f "$SIB_CONF" ] || return 1
    grep -q 'si_mapping_info' "$SIB_CONF" || return 1
    tac "$SIB_CONF" \
        | sed -E '0,/([[:space:]]*)si_mapping_info[[:space:]]*=[[:space:]]*\[[^]]*\]/s//\1si_mapping_info = [ 12 ]/' \
        | tac > "$SIB_CONF.cmas_tmp" \
        && mv "$SIB_CONF.cmas_tmp" "$SIB_CONF"
}

# Disable SIB12 scheduling: empty only the si_mapping_info lists that carry 12.
cmas_disable() {
    cmas_enabled || return 0
    sed -i -E '/si_mapping_info/ s/\[[^]]*\b12\b[^]]*\]/[ ]/' "$SIB_CONF"
}

# ---------------------------------------------------------------------------
# Process helpers
# ---------------------------------------------------------------------------
is_running() { pgrep -x "$1" >/dev/null 2>&1; }

# hackrf_present -> 0 when a HackRF One is detected on USB, 1 otherwise.
# Overridable for tests: CMAS4G_HACKRF_PRESENT=1|0 forces the answer.
hackrf_present() {
    case "${CMAS4G_HACKRF_PRESENT:-auto}" in
        1|yes|true)  return 0 ;;
        0|no|false)  return 1 ;;
    esac
    have_cmd hackrf_info || return 1
    hackrf_info >/dev/null 2>&1
}

# hackrf_tx_state -> prints "running" | "missing" | "zmq-only"
# Decision shared by verify_cmas.sh and the self-tests: hackrf_transfer is
# only mandatory when a HackRF device is actually attached; without a device
# the cell is a legitimate ZMQ-only software cell (nothing radiates).
hackrf_tx_state() {
    if is_running hackrf_transfer; then
        echo "running"
    elif hackrf_present; then
        echo "missing"
    else
        echo "zmq-only"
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
# RF transmit confirmation gate
# ---------------------------------------------------------------------------
# confirm_transmit [ASSUMED_YES]
#   Typed gate before any RF start. The user must type exactly YES on a TTY.
#   Bypassed when ASSUMED_YES=1 (a -y/--yes flag was passed) or when
#   CMAS_ASSUME_CAGE=1 is set in the environment (automation / test rigs).
#   Non-interactive without a bypass: refuse (fail closed). Returns 1 on abort.
confirm_transmit() {
    local assumed="${1:-0}"
    if [ "$assumed" = "1" ] || [ "${CMAS_ASSUME_CAGE:-0}" = "1" ]; then
        return 0
    fi
    printf "%b\n" "${RED}=================================================================${NC}"
    printf "%b\n" "${RED}  RF TRANSMISSION IS ABOUT TO START${NC}"
    printf "%b\n" "${RED}  Confirm the cell is inside a Faraday cage and that you are${NC}"
    printf "%b\n" "${RED}  authorized to transmit. Unauthorized transmission is illegal.${NC}"
    printf "%b\n" "${RED}=================================================================${NC}"
    if [ ! -t 0 ]; then
        log_cmd err "Refusing to start RF non-interactively without confirmation."
        log_cmd err "Re-run on a TTY, pass -y/--yes, or set CMAS_ASSUME_CAGE=1."
        return 1
    fi
    local reply
    read -rp "Type YES to transmit: " reply || return 1
    if [ "$reply" != "YES" ]; then
        log_cmd err "Aborted: expected YES, got '$reply'."
        return 1
    fi
    return 0
}

# ---------------------------------------------------------------------------
# EARFCN -> band/frequency mapping (3GPP TS 36.101 Table 5.7.3-1, FDD subset)
#
# _earfcn_row below is the CANONICAL superset table for this project, covering
# bands 1,2,3,4,5,7,8,12,13,14,17,20,25,26,28,66,71 (config/switch_band.sh
# carries the same rows).  Public helpers: earfcn_band, earfcn_dl_mhz,
# earfcn_dl_hz, earfcn_label.
#
# earfcn_to_hz <earfcn> prints the DL carrier frequency in Hz derived from
# the table (e.g. 650 -> 1935000000) and returns 1 for an unknown EARFCN.
# Use it wherever a hackrf_transfer -f value is needed; the HackRF tooling
# calls it by this name (it wraps earfcn_dl_hz).
# ---------------------------------------------------------------------------
earfcn_dl_hz() {
    local mhz
    mhz="$(earfcn_dl_mhz "$1")" || return 1
    awk -v m="$mhz" 'BEGIN{printf "%.0f", m*1e6}'
}

# DL carrier frequency in Hz for an EARFCN (see the section comment above).
# Canonical name expected by the HackRF tooling; wraps earfcn_dl_hz.
earfcn_to_hz() { earfcn_dl_hz "$1"; }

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
17 5730 5849 734 5730
20 6150 6449 791 6150
25 8040 8689 1930 8040
26 8690 9039 859 8690
28 9210 9659 758 9210
66 66436 67335 2110 66436
71 68586 68935 617 68586"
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

# earfcn_valid N -> 0 when N falls inside a known FDD band range of the
# canonical _earfcn_row table, 1 otherwise (non-numeric or out of range).
earfcn_valid() { earfcn_band "$1" >/dev/null 2>&1; }

# Human-readable valid ranges, printed by the setters when rejecting an
# out-of-range EARFCN (mirrors the canonical _earfcn_row table).
earfcn_valid_ranges() {
    cat <<'EOF'
Valid EARFCN ranges (3GPP TS 36.101 FDD):
  Band 1: 0-599        Band 2: 600-1199      Band 3: 1200-1949
  Band 4: 1950-2399    Band 5: 2400-2649     Band 7: 2750-3449
  Band 8: 3450-3799    Band 12: 5010-5179    Band 13: 5180-5279
  Band 14: 5280-5379   Band 17: 5730-5849    Band 20: 6150-6449
  Band 25: 8040-8689   Band 26: 8690-9039    Band 28: 9210-9659
  Band 66: 66436-67335 Band 71: 68586-68935
EOF
}

# ---------------------------------------------------------------------------
# CMAS type label
# ---------------------------------------------------------------------------
cmas_type_name() {
    case "$1" in
        0x1112|4370) echo "Presidential Alert" ;;
        0x1113|4371) echo "Extreme Threat" ;;
        0x1114|4372) echo "Severe Threat" ;;
        0x1115|4373) echo "AMBER Alert" ;;
        0x1116|4374) echo "RMT Test" ;;
        0x1117|4375) echo "Exercise Alert" ;;
        0x1118|4376) echo "Operator Test" ;;
        *) echo "Unknown" ;;
    esac
}

# ---------------------------------------------------------------------------
# Serial-number state (TS 23.041 §9.4.1.2.1)
# Per-message_id bases spaced 0x400 apart; the low 10 bits are the update
# number, which auto-increments (wraps 1023 -> 0, 1024 values per type) so
# phones treat every new alert as new.
# ---------------------------------------------------------------------------
CMAS4G_STATE_DIR="${CMAS4G_STATE_DIR:-/var/lib/cmas-pws-4g}"
CMAS4G_SERIAL_STATE="$CMAS4G_STATE_DIR/serial_state"

serial_current() {
    local mid="$1"
    [ -f "$CMAS4G_SERIAL_STATE" ] && grep -E "^$mid=" "$CMAS4G_SERIAL_STATE" | cut -d= -f2 || echo 0
}

serial_next() {
    local mid="$1" base
    base=$(cmas_serial_base "$mid")
    [ -z "$base" ] && return 1
    mkdir -p "$CMAS4G_STATE_DIR"
    local n current
    current=$(serial_current "$mid")
    n=$(( (current + 1) & 0x3FF ))
    # persist
    grep -vE "^$mid=" "$CMAS4G_SERIAL_STATE" 2>/dev/null > "$CMAS4G_SERIAL_STATE.tmp" || true
    echo "$mid=$n" >> "$CMAS4G_SERIAL_STATE.tmp"
    mv "$CMAS4G_SERIAL_STATE.tmp" "$CMAS4G_SERIAL_STATE"
    echo $(( base + n ))
}

# Base serial for a given message_id (hex string, e.g. 0x1112). Bases are
# spaced 0x400 apart so the 10-bit update number never collides with the
# next type's range.
cmas_serial_base() {
    case "$1" in
        0x1112|4370) echo $((0x0C00)) ;;
        0x1113|4371) echo $((0x1000)) ;;
        0x1114|4372) echo $((0x1400)) ;;
        0x1115|4373) echo $((0x1800)) ;;
        0x1116|4374) echo $((0x1C00)) ;;
        0x1117|4375) echo $((0x2000)) ;;
        0x1118|4376) echo $((0x2400)) ;;
        *) return 1 ;;
    esac
}

set_serial() {
    local serial="$1"
    sed -i -E "s|^[[:space:]]*serial_num[[:space:]]*=[[:space:]]*[^;]+;|    serial_num = ${serial};|" "$SIB_CONF"
}

# ---------------------------------------------------------------------------
# RF backend selection (persisted; used by the menu, cmas4g-restart and friends)
# ---------------------------------------------------------------------------
CMAS4G_RF_MODE_FILE="$CMAS4G_STATE_DIR/rf_mode"

get_rf_mode() {
    local mode=""
    [ -f "$CMAS4G_RF_MODE_FILE" ] && mode="$(cat "$CMAS4G_RF_MODE_FILE" 2>/dev/null)"
    case "$mode" in
        usrp|hackrf) echo "$mode" ;;
        *) echo "usrp" ;;
    esac
}

set_rf_mode() {
    case "$1" in
        usrp|hackrf) ;;
        *) log_cmd err "Unknown RF mode '$1'; use 'usrp' or 'hackrf'"; return 1 ;;
    esac
    mkdir -p "$CMAS4G_STATE_DIR"
    echo "$1" > "$CMAS4G_RF_MODE_FILE"
}

rf_mode_label() {
    case "$1" in
        usrp)   echo "USRP B210 (direct UHD)" ;;
        hackrf) echo "HackRF One (ZMQ bridge)" ;;
        *)      echo "${1:-unknown}" ;;
    esac
}
