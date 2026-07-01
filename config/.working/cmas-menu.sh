#!/bin/bash
#
# scripts/cmas-menu.sh - interactive CMAS/ETWS base-station menu
#
# Run as root (or it will re-exec itself with sudo).

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
source "$PROJECT_ROOT/scripts/cmas_common.sh"

# Re-exec under sudo if not root.
if [ "$(id -u)" -ne 0 ]; then
    exec sudo -E "$0" "$@"
fi

press_enter() { read -rp "Press Enter to continue ..." _; }

clear_header() {
    clear 2>/dev/null || true
    printf "\n%b\n" "${CYAN}╔══════════════════════════════════════════════════════════════╗${NC}"
    printf "%b\n" "${CYAN}║${NC}        ${YELLOW}CMAS/ETWS BASE STATION CONTROL MENU${NC}                 ${CYAN}║${NC}"
    printf "%b\n" "${CYAN}╚══════════════════════════════════════════════════════════════╝${NC}"
}

show_status() {
    printf "\n%b\n" "${BLUE}STATUS${NC}"
    printf "  EPC:       %b\n" "$(is_running srsepc && echo "${GREEN}running${NC}" || echo "${RED}stopped${NC}")"
    printf "  eNB:       %b\n" "$(is_running srsenb && echo "${GREEN}running${NC}" || echo "${RED}stopped${NC}")"
    printf "  HackRF:    %b\n" "$(is_running hackrf_transfer && echo "${GREEN}running${NC}" || echo "${RED}stopped${NC}")"
    printf "  PLMN:      %s-%s\n" "$(get_mcc)" "$(get_mnc)"
    printf "  EARFCN:    %s (%s)\n" "$(get_earfcn)" "$(earfcn_label "$(get_earfcn)")"
    printf "  CMAS:      %b\n" "$(cmas_enabled && echo "${GREEN}enabled${NC}" || echo "${YELLOW}disabled${NC}")"
    printf "  Type:      %s\n" "$(cmas_type_name "$(get_msg_id)")"
    printf "  Message:   \"%s\"\n\n" "$(get_msg)"
}

change_message() {
    printf "\n%b\n" "${BLUE}CHANGE ALERT MESSAGE${NC}"
    printf "Current: \"%s\"\n\n" "$(get_msg)"
    read -rp "New message: " msg
    if [ -z "$msg" ]; then echo "No change."; press_enter; return; fi
    set_msg "$msg"
    log_cmd ok "Message updated."
    press_enter
}

change_type() {
    printf "\n%b\n" "${BLUE}CHANGE CMAS ALERT TYPE${NC}"
    echo "  1) Presidential Alert  (0x1112)"
    echo "  2) Extreme Threat      (0x1113)"
    echo "  3) Severe Threat       (0x1114)"
    echo "  4) AMBER Alert         (0x1115)"
    echo "  5) RMT Test            (0x1116)"
    echo "  6) Exercise Alert      (0x1117)"
    echo "  7) Operator Test       (0x1118)"
    read -rp "Select (1-7): " ch
    case "$ch" in
        1) set_msg_id "0x1112" ;;
        2) set_msg_id "0x1113" ;;
        3) set_msg_id "0x1114" ;;
        4) set_msg_id "0x1115" ;;
        5) set_msg_id "0x1116" ;;
        6) set_msg_id "0x1117" ;;
        7) set_msg_id "0x1118" ;;
        *) echo "Invalid selection"; press_enter; return ;;
    esac
    log_cmd ok "Alert type set to $(cmas_type_name "$(get_msg_id)")."
    press_enter
}

change_band() {
    printf "\n%b\n" "${BLUE}CHANGE BAND / EARFCN${NC}"
    echo "  1) Band 2  - EARFCN 650  [default]"
    echo "  2) Band 4  - EARFCN 2175"
    echo "  3) Band 5  - EARFCN 2525"
    echo "  4) Band 7  - EARFCN 3350"
    echo "  5) Band 12 - EARFCN 5095"
    echo "  6) Band 13 - EARFCN 5230"
    echo "  7) Band 66 - EARFCN 66886"
    echo "  8) Enter custom EARFCN"
    read -rp "Select (1-8): " ch
    local earfcn=""
    case "$ch" in
        1) earfcn="650" ;;
        2) earfcn="2175" ;;
        3) earfcn="2525" ;;
        4) earfcn="3350" ;;
        5) earfcn="5095" ;;
        6) earfcn="5230" ;;
        7) earfcn="66886" ;;
        8) read -rp "EARFCN: " earfcn ;;
        *) echo "Invalid selection"; press_enter; return ;;
    esac
    if [[ ! "$earfcn" =~ ^[0-9]+$ ]]; then
        echo "Invalid EARFCN"; press_enter; return
    fi
    set_earfcn "$earfcn"
    log_cmd ok "EARFCN set to $earfcn ($(earfcn_label "$earfcn"))."
    press_enter
}

view_logs() {
    printf "\n%b\n" "${BLUE}VIEW LOGS${NC}"
    echo "  1) eNB     ($LOG_DIR/cmas_enb.log)"
    echo "  2) EPC     ($LOG_DIR/cmas_epc.log)"
    echo "  3) HackRF  ($LOG_DIR/cmas_hackrf.log)"
    echo "  4) Back"
    read -rp "Select (1-4): " ch
    case "$ch" in
        1) [ -f "$LOG_DIR/cmas_enb.log" ] && tail -f "$LOG_DIR/cmas_enb.log" ;;
        2) [ -f "$LOG_DIR/cmas_epc.log" ] && tail -f "$LOG_DIR/cmas_epc.log" ;;
        3) [ -f "$LOG_DIR/cmas_hackrf.log" ] && tail -f "$LOG_DIR/cmas_hackrf.log" ;;
    esac
}

while true; do
    clear_header
    show_status

    echo "  1) Start CMAS (USRP)"
    echo "  2) Start CMAS (HackRF)"
    echo "  3) Stop CMAS"
    echo "  4) Change alert message"
    echo "  5) Change CMAS type (message_id)"
    echo "  6) Change band / EARFCN"
    echo "  7) View logs"
    echo "  8) Run system test"
    echo "  9) Verify status"
    echo "  0) Exit"
    echo ""
    read -rp "Select option: " ch

    case "$ch" in
        1) "$START_CMAS" usrp >/dev/null 2>&1 & sleep 2; press_enter ;;
        2) "$START_CMAS" hackrf >/dev/null 2>&1 & sleep 2; press_enter ;;
        3) "$STOP_CMAS"; press_enter ;;
        4) change_message ;;
        5) change_type ;;
        6) change_band ;;
        7) view_logs ;;
        8) "$PROJECT_ROOT/tests/run-tests.sh"; press_enter ;;
        9) "$VERIFY_CMAS"; press_enter ;;
        0) echo "Exiting menu (services keep running)."; exit 0 ;;
        *) echo "Invalid option"; press_enter ;;
    esac
done
