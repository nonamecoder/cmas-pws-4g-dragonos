#!/bin/bash
#
# scripts/cmas-menu.sh - interactive CMAS/ETWS base-station menu (4G/LTE)
#
# Wraps start_cmas.sh / stop_cmas.sh / verify_cmas.sh and the config helpers
# from cmas_common.sh.  Alert text, type, band, PLMN and serials are written
# straight into config/*.conf; the RF backend choice persists in
# /var/lib/cmas-pws-4g/rf_mode.  Run as root (it re-execs itself with sudo).

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
source "$PROJECT_ROOT/scripts/cmas_common.sh"

usage() {
    cat <<EOF
Usage: $(basename "$0")

Interactive CMAS/ETWS base-station menu (4G/LTE): live status, start/stop,
alert message and type, serial numbers, band/EARFCN, PLMN, RF backend and
clock source, logs, self-tests, verify, and .bin capture. Run as root (the
menu re-execs itself with sudo).

Options:
  -h, --help    show this help and exit
EOF
}

case "${1:-}" in
    -h|--help) usage; exit 0 ;;
    "") ;;
    *) usage >&2; exit 2 ;;
esac

# Re-exec under sudo if not root.
if [ "$(id -u)" -ne 0 ]; then
    exec sudo -E "$0" "$@"
fi

MENU_WIDTH=62

press_enter() { read -rp "Press Enter to continue ..." _ || true; }

# ---------------------------------------------------------------------------
# UI helpers
# ---------------------------------------------------------------------------
menu_header() {
    local title="$1" pad lpad rpad
    clear 2>/dev/null || true
    pad=$((MENU_WIDTH - ${#title})); lpad=$((pad / 2)); rpad=$((pad - lpad))
    printf "\n%b\n" "${CYAN}╔$(printf '═%.0s' $(seq $((MENU_WIDTH + 2))))╗${NC}"
    printf "%b\n" "${CYAN}║${NC} $(printf "%${lpad}s" "")${YELLOW}${title}${NC}$(printf "%${rpad}s" "") ${CYAN}║${NC}"
    printf "%b\n" "${CYAN}╚$(printf '═%.0s' $(seq $((MENU_WIDTH + 2))))╝${NC}"
    printf "%b\n" "${RED}Transmit only inside a Faraday cage, with authorization.${NC}"
}

menu_section() { printf "%b\n" "${BLUE}  ── $1 ──${NC}"; }

state_word() { [ "$1" = "up" ] && printf "%b" "${GREEN}running${NC}" || printf "%b" "${RED}stopped${NC}"; }

# tail -f a log; Ctrl-C kills tail but not the menu itself.
follow_log() {
    local f="$1" n="${2:-80}"
    if [ ! -f "$f" ]; then
        log_cmd warn "No log yet: $f"
        press_enter
        return
    fi
    trap '' INT
    ( trap - INT; exec tail -n "$n" -f "$f" )
    trap - INT
}

# "3138" -> "3138 (0x0C42)"; a serial stored as hex ("0x0C42") is normalised
# to the same "dec (hex)" form instead of "0x0C42 (0x0C42)".
# Passthrough on weird input.
fmt_serial() {
    local s="$1" dec="" hex=""
    [ -z "$s" ] && { echo "?"; return; }
    case "$s" in
        0[xX]*) dec="$(printf '%d' "$s" 2>/dev/null)" ;;  # stored as hex
        *[!0-9]*) echo "$s"; return ;;                   # weird input
        *) dec=$((10#$s)) ;;                             # decimal (force base 10)
    esac
    [ -n "$dec" ] || { echo "$s"; return; }
    hex="$(printf '0x%04X' "$dec" 2>/dev/null)" || { echo "$s"; return; }
    echo "$dec ($hex)"
}

# ---------------------------------------------------------------------------
# Status
# ---------------------------------------------------------------------------
show_status() {
    local epc=down enb=down hrf=down mode onair msgid
    is_running srsepc && epc=up
    is_running srsenb && enb=up
    is_running hackrf_transfer && hrf=up
    mode="$(get_rf_mode)"
    onair=""
    if [ "$enb" = "up" ]; then
        if pgrep -a srsenb | grep -q "enb_hackrf.conf"; then onair="hackrf"; else onair="usrp"; fi
    fi
    msgid="$(get_msg_id)"

    printf "\n%b\n" "${BLUE}STATUS${NC}"
    printf "  %-11s %b\n" "Services" \
        "EPC $(state_word $epc)  ·  eNB $(state_word $enb)  ·  HackRF $(state_word $hrf)"
    if [ -n "$onair" ]; then
        printf "  %-11s %s %b\n" "RF backend" "$(rf_mode_label "$mode")" \
            "${CYAN}(on air: $onair)${NC}"
    else
        printf "  %-11s %s\n" "RF backend" "$(rf_mode_label "$mode")"
    fi
    printf "  %-11s %s, EARFCN %s\n" "Cell" "$(earfcn_label "$(get_earfcn)")" "$(get_earfcn)"
    printf "  %-11s %s\n" "Clock" "$(get_clock)"
    printf "  %-11s %s-%s\n" "PLMN" "$(get_mcc)" "$(get_mnc)"
    printf "  %-11s %b\n" "CMAS SIB12" \
        "$(cmas_enabled && echo "${GREEN}scheduled${NC}" || echo "${YELLOW}not scheduled${NC}")"
    printf "  %-11s %s [%s]\n" "Alert" "$(cmas_type_name "$msgid")" "$msgid"
    printf "  %-11s %s, update count %s (auto-increments each broadcast)\n" \
        "Serial" "$(fmt_serial "$(get_serial)")" "$(serial_current "$msgid")"
    printf "  %-11s \"%s\"\n\n" "Message" "$(get_msg)"
}

# ---------------------------------------------------------------------------
# Broadcast control
# ---------------------------------------------------------------------------
start_broadcast() {
    menu_section "START BROADCAST"
    local mode need_hackrf=0 waited=0
    mode="$(get_rf_mode)"
    [ "$mode" = "hackrf" ] && need_hackrf=1
    safety_banner
    # Typed RF confirmation gate (the start script gets -y once it passed here,
    # so it does not re-prompt from behind its redirected output).
    if ! confirm_transmit 0; then
        log_cmd info "Start aborted - nothing was transmitted."
        press_enter
        return
    fi

    # HackRF path: capture a 30-second baseband file first, then loop it.
    # This avoids the live ZMQ->HackRF clock/saturation issues and gives the
    # user a clear progress bar while the capture runs.
    if [ "$mode" = "hackrf" ]; then
        local msg gen_out binfile
        msg="$(get_msg)"
        log_cmd info "HackRF mode: capturing 30 s baseband file first ..."
        gen_out=$("$PROJECT_ROOT/scripts/generate_hackrf_bin.sh" "$msg" 30 2>&1)
        printf '%s\n' "$gen_out"
        binfile=$(printf '%s\n' "$gen_out" | grep -oP 'Saved loop-ready:\s+\K.*' | head -n1)
        if [ -z "$binfile" ] || [ ! -f "$binfile" ]; then
            log_cmd err "HackRF capture failed - check option 9 (logs)."
            press_enter
            return
        fi
        log_cmd ok "Captured: $(basename "$binfile")"
        log_cmd info "Starting HackRF loop TX (Ctrl+C in the menu or option 2 to stop) ..."
        "$STOP_CMAS" >/dev/null 2>&1 || true
        setsid "$PROJECT_ROOT/scripts/transmit_hackrf_bin.sh" "$binfile" -y >"$LOG_DIR/cmas_hackrf.log" 2>&1 &
        echo $! > "$CMAS4G_PID_HACKRF"
        waited=0
        while [ "$waited" -lt 15 ]; do
            if is_running hackrf_transfer; then
                log_cmd ok "HackRF is on the air, looping the 30 s capture."
                press_enter
                return
            fi
            sleep 1; waited=$((waited + 1))
        done
        log_cmd err "HackRF transmit stage did not start - check $LOG_DIR/cmas_hackrf.log"
        tail -n 10 "$LOG_DIR/cmas_hackrf.log" 2>/dev/null || true
        press_enter
        return
    fi

    log_cmd info "Starting via $(rf_mode_label "$mode") (output: $LOG_DIR/cmas_start.out) ..."
    "$START_CMAS" "$mode" -y >"$LOG_DIR/cmas_start.out" 2>&1 &
    while [ "$waited" -lt 30 ]; do
        if is_running srsepc && is_running srsenb \
           && { [ "$need_hackrf" -eq 0 ] || is_running hackrf_transfer; }; then
            log_cmd ok "CMAS base station is on the air ($(rf_mode_label "$mode"))."
            press_enter
            return
        fi
        sleep 2; waited=$((waited + 2))
    done
    log_cmd err "Services did not all come up within 30s - check option 9 (logs)."
    tail -n 5 "$LOG_DIR/cmas_start.out" 2>/dev/null || true
    press_enter
}

stop_broadcast() {
    menu_section "STOP BROADCAST"
    "$STOP_CMAS"
    press_enter
}

# ---------------------------------------------------------------------------
# Alert settings
# ---------------------------------------------------------------------------
change_message() {
    menu_section "CHANGE ALERT MESSAGE"
    local msg
    printf "Current: \"%s\"\n\n" "$(get_msg)"
    read -rp "New message: " msg || { echo; press_enter; return; }
    if [ -z "$msg" ]; then echo "No change."; press_enter; return; fi
    if ! validate_alert_msg "$msg"; then
        press_enter; return
    fi
    set_msg "$msg"
    log_cmd ok "Message updated. Restart the broadcast to apply (option 1)."
    press_enter
}

change_type() {
    menu_section "CHANGE CMAS ALERT TYPE"
    local ch id base n
    echo "  1) Presidential Alert  (0x1112)"
    echo "  2) Extreme Threat      (0x1113)"
    echo "  3) Severe Threat       (0x1114)"
    echo "  4) AMBER Alert         (0x1115)"
    echo "  5) RMT Test            (0x1116)"
    echo "  6) Exercise Alert      (0x1117)"
    echo "  7) Operator Test       (0x1118)"
    echo "  0) Back"
    read -rp "Select (0-7): " ch || { echo; press_enter; return; }
    case "$ch" in
        1) set_msg_id "0x1112" ;;
        2) set_msg_id "0x1113" ;;
        3) set_msg_id "0x1114" ;;
        4) set_msg_id "0x1115" ;;
        5) set_msg_id "0x1116" ;;
        6) set_msg_id "0x1117" ;;
        7) set_msg_id "0x1118" ;;
        0) return ;;
        *) echo "Invalid selection"; press_enter; return ;;
    esac
    # Rebase serial_num onto the new type's base (keeps the serial meaningful).
    id="$(get_msg_id)"; base="$(cmas_serial_base "$id")"; n="$(serial_current "$id")"
    [ -n "$base" ] && set_serial "$((base + n))"
    log_cmd ok "Alert type set to $(cmas_type_name "$id") [$id]. Restart the broadcast to apply (option 1)."
    press_enter
}

serial_menu() {
    local ch id s
    while true; do
        id="$(get_msg_id)"
        echo ""
        menu_section "SERIAL NUMBERS (TS 23.041)"
        printf "  Active serial:  %s for %s [%s]\n" \
            "$(fmt_serial "$(get_serial)")" "$(cmas_type_name "$id")" "$id"
        printf "  Update counts:  %s\n" \
            "$([ -f "$CMAS4G_SERIAL_STATE" ] && paste -sd'  ' "$CMAS4G_SERIAL_STATE" || echo "none yet")"
        echo "  The update count auto-increments on every Start/Restart so phones"
        echo "  treat each broadcast as a new alert."
        echo "   1) Bump serial now"
        echo "   2) Reset update counters"
        echo "   0) Back"
        read -rp "Select (0-2): " ch || { echo; return; }
        case "$ch" in
            1)
                if s="$(serial_next "$id" 2>/dev/null)"; then
                    set_serial "$s"
                    log_cmd ok "Serial bumped to $(fmt_serial "$s"). Restart the broadcast to apply (option 1)."
                else
                    log_cmd err "Unknown message_id '$id'; cannot compute a serial."
                fi
                ;;
            2) rm -f "$CMAS4G_SERIAL_STATE"; log_cmd ok "Update counters reset." ;;
            0) return ;;
            *) echo "Invalid selection" ;;
        esac
    done
}

# ---------------------------------------------------------------------------
# Cell / RF settings
# ---------------------------------------------------------------------------
change_band() {
    menu_section "CHANGE BAND / EARFCN"
    local ch earfcn=""
    echo "  1) Band 2  - EARFCN 650  [default]"
    echo "  2) Band 3  - EARFCN 1575"
    echo "  3) Band 4  - EARFCN 2175"
    echo "  4) Band 5  - EARFCN 2525"
    echo "  5) Band 7  - EARFCN 3350"
    echo "  6) Band 12 - EARFCN 5095"
    echo "  7) Band 13 - EARFCN 5230"
    echo "  8) Band 28 - EARFCN 9410"
    echo "  9) Band 66 - EARFCN 66886"
    echo " 10) Enter custom EARFCN"
    echo "  0) Back"
    read -rp "Select (0-10): " ch || { echo; press_enter; return; }
    case "$ch" in
        1) earfcn="650" ;;
        2) earfcn="1575" ;;
        3) earfcn="2175" ;;
        4) earfcn="2525" ;;
        5) earfcn="3350" ;;
        6) earfcn="5095" ;;
        7) earfcn="5230" ;;
        8) earfcn="9410" ;;
        9) earfcn="66886" ;;
        10) read -rp "EARFCN: " earfcn || { echo; press_enter; return; } ;;
        0) return ;;
        *) echo "Invalid selection"; press_enter; return ;;
    esac
    if [[ ! "$earfcn" =~ ^[0-9]+$ ]]; then
        log_cmd err "Invalid EARFCN '$earfcn'"; press_enter; return
    fi
    if ! earfcn_valid "$earfcn"; then
        log_cmd err "EARFCN $earfcn is outside every known band range; not applied."
        earfcn_valid_ranges
        press_enter; return
    fi
    set_earfcn "$earfcn"
    log_cmd ok "EARFCN set to $earfcn ($(earfcn_label "$earfcn")). Restart the broadcast to apply (option 1)."
    press_enter
}

change_plmn() {
    menu_section "CHANGE PLMN (MCC-MNC)"
    local mcc mnc
    printf "Current: %s-%s\n\n" "$(get_mcc)" "$(get_mnc)"
    read -rp "New MCC (3 digits, e.g. 001): " mcc || { echo; press_enter; return; }
    [ -z "$mcc" ] && { echo "No change."; press_enter; return; }
    read -rp "New MNC (2-3 digits, e.g. 01): " mnc || { echo; press_enter; return; }
    [ -z "$mnc" ] && { echo "No change."; press_enter; return; }
    if [[ ! "$mcc" =~ ^[0-9]{3}$ ]] || [[ ! "$mnc" =~ ^[0-9]{2,3}$ ]]; then
        log_cmd err "Invalid PLMN '$mcc-$mnc' (MCC = 3 digits, MNC = 2-3 digits)."
        press_enter; return
    fi
    set_plmn "$mcc" "$mnc"
    log_cmd ok "PLMN set to $mcc-$mnc. Restart the broadcast to apply (option 1)."
    press_enter
}

change_rf_mode() {
    menu_section "CHANGE RF BACKEND"
    local cur ch new
    cur="$(get_rf_mode)"
    printf "Current: %s\n\n" "$(rf_mode_label "$cur")"
    echo "  1) USRP B210  (direct UHD)"
    echo "  2) HackRF One (ZMQ bridge)"
    echo "  0) Back"
    read -rp "Select (0-2): " ch || { echo; press_enter; return; }
    case "$ch" in
        1) new="usrp" ;;
        2) new="hackrf" ;;
        0) return ;;
        *) echo "Invalid selection"; press_enter; return ;;
    esac
    set_rf_mode "$new"
    log_cmd ok "RF backend set to $(rf_mode_label "$new"). Used by the next Start/Restart (option 1)."
    if is_running srsenb; then
        log_cmd warn "A broadcast is running - restart it (option 1) to switch backends."
    fi
    press_enter
}

change_clock() {
    menu_section "CLOCK SOURCE (USRP B210 path)"
    local cur ch new
    cur="$(get_clock)"
    printf "Current: %s\n\n" "$cur"
    echo "  1) internal - B210 onboard oscillator [default]"
    echo "  2) external - 10 MHz reference input"
    echo "  3) gpsdo    - GPS-disciplined oscillator"
    echo "  0) Back"
    read -rp "Select (0-3): " ch || { echo; press_enter; return; }
    case "$ch" in
        1) new="internal" ;;
        2) new="external" ;;
        3) new="gpsdo" ;;
        0) return ;;
        *) echo "Invalid selection"; press_enter; return ;;
    esac
    set_clock "$new" || { press_enter; return; }
    log_cmd ok "Clock source set to $new (device_args in enb_usrp.conf). Restart the broadcast to apply (option 1)."
    press_enter
}

rf_menu() {
    local ch
    while true; do
        echo ""
        menu_section "RF BACKEND / CLOCK"
        printf "  Backend: %s\n" "$(rf_mode_label "$(get_rf_mode)")"
        printf "  Clock:   %s (USRP path only; rewrites device_args in enb_usrp.conf)\n" "$(get_clock)"
        echo "   1) Change RF backend"
        echo "   2) Clock source (internal/external/gpsdo)"
        echo "   0) Back"
        read -rp "Select (0-2): " ch || { echo; return; }
        case "$ch" in
            1) change_rf_mode ;;
            2) change_clock ;;
            0) return ;;
            *) echo "Invalid selection" ;;
        esac
    done
}

# ---------------------------------------------------------------------------
# Maintenance
# ---------------------------------------------------------------------------
view_logs() {
    local ch
    menu_section "VIEW LOGS (Ctrl-C stops following)"
    echo "  1) eNB      ($LOG_DIR/cmas_enb.log)"
    echo "  2) EPC      ($LOG_DIR/cmas_epc.log)"
    echo "  3) HackRF   ($LOG_DIR/cmas_hackrf.log)"
    echo "  4) Startup  ($LOG_DIR/cmas_start.out)"
    echo "  0) Back"
    read -rp "Select (0-4): " ch || { echo; return; }
    case "$ch" in
        1) follow_log "$LOG_DIR/cmas_enb.log" 100 ;;
        2) follow_log "$LOG_DIR/cmas_epc.log" 100 ;;
        3) follow_log "$LOG_DIR/cmas_hackrf.log" 100 ;;
        4) follow_log "$LOG_DIR/cmas_start.out" 50 ;;
        0) return ;;
        *) echo "Invalid selection"; press_enter ;;
    esac
}

generate_hackrf_bin_menu() {
    printf "\n%b\n" "${BLUE}GENERATE HACKRF .BIN FILE${NC}"
    local msg seconds
    printf "Current message: \"%s\"\n" "$(get_msg)"
    read -rp "Message to encode (Enter for current): " msg
    [ -z "$msg" ] && msg="$(get_msg)"
    read -rp "Seconds to capture (default 30): " seconds
    seconds="${seconds:-30}"
    if [[ ! "$seconds" =~ ^[0-9]+$ ]] || [ "$seconds" -lt 1 ]; then
        log_cmd err "Seconds must be a positive integer (got '$seconds')."
        press_enter; return
    fi
    seconds=$((10#$seconds))
    "$PROJECT_ROOT/scripts/generate_hackrf_bin.sh" "$msg" "$seconds"
    press_enter
}

transmit_hackrf_bin_menu() {
    printf "\n%b\n" "${BLUE}TRANSMIT SAVED .BIN FILE ON HACKRF${NC}"
    "$PROJECT_ROOT/scripts/transmit_hackrf_bin.sh"
    press_enter
}

# Kept for backwards compatibility: old "Capture to .bin" menu option.
capture_to_bin() {
    generate_hackrf_bin_menu
}

# ---------------------------------------------------------------------------
# Main loop
# ---------------------------------------------------------------------------
while true; do
    menu_header "CMAS/ETWS BASE STATION - 4G LTE (srsRAN)"
    show_status

    menu_section "Broadcast"
    echo "   1) Start/Restart broadcast"
    echo "   2) Stop broadcast"
    menu_section "Alert"
    echo "   3) Change alert message"
    echo "   4) Change alert type"
    echo "   5) Serial numbers ..."
    menu_section "Cell / RF"
    echo "   6) Change band / EARFCN"
    echo "   7) Change PLMN (MCC-MNC)"
    echo "   8) RF backend / clock source ..."
    menu_section "Maintenance"
    echo "   9) View logs"
    echo "  10) Run system tests"
    echo "  11) Verify status"
    echo "  12) Generate HackRF .bin file"
    echo "  13) Transmit saved .bin file on HackRF"
    echo "   0) Exit"
    echo ""
    read -rp "Select option: " ch || { echo; exit 0; }

    case "$ch" in
        1) start_broadcast ;;
        2) stop_broadcast ;;
        3) change_message ;;
        4) change_type ;;
        5) serial_menu ;;
        6) change_band ;;
        7) change_plmn ;;
        8) rf_menu ;;
        9) view_logs ;;
        10) "$PROJECT_ROOT/tests/run-tests.sh"; press_enter ;;
        11) "$VERIFY_CMAS"; press_enter ;;
        12) generate_hackrf_bin_menu ;;
        13) transmit_hackrf_bin_menu ;;
        0|q|Q) echo "Exiting menu (services keep running)."; exit 0 ;;
        *) echo "Invalid option"; press_enter ;;
    esac
done
