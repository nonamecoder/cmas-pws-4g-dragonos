#!/bin/bash
#####################################################################
# switch_band.sh  -  change the LTE band / EARFCN of the CMAS test cell
# cmas-pws-4g-dragonos
#
# Rewrites the active dl_earfcn in every eNB config (enb.conf, enb_usrp.conf,
# enb_hackrf.conf) and in rr.conf, then reports the resulting carrier
# frequency. Restart the cell afterwards to apply.
#
# Usage:
#   switch_band.sh                 # interactive menu
#   switch_band.sh <band>          # preset band: 2 3 4 5 7 12 13 28 66
#   switch_band.sh earfcn <N>      # explicit DL EARFCN
#
# On the HackRF path the real carrier is set by hackrf_transfer -f, so this
# script also prints the matching -f value to use.
#####################################################################
set -euo pipefail

# Config directory = the directory this script lives in (the project config/).
CONF_DIR="${CMAS_CONF_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"

ENB_CONFS=(enb.conf enb_usrp.conf enb_hackrf.conf)
RR_CONF="rr.conf"

# ---- band -> default EARFCN (test-friendly LTE FDD bands) ----
# Defaults sit mid-range of the canonical EARFCN table in
# scripts/cmas_common.sh (_earfcn_row): band 3 spans 1200-1949, band 28
# spans 9210-9659.
band_earfcn() {
    case "$1" in
        2)  echo 650   ;;   # PCS 1900 (~1935 MHz, project default for USRP B210)
        3)  echo 1575  ;;   # 1800 (DCS)
        4)  echo 2175  ;;   # AWS-1
        5)  echo 2525  ;;   # 850
        7)  echo 3350  ;;   # 2600 (project old default)
        12) echo 5095  ;;   # 700
        13) echo 5230  ;;   # 700 c
        28) echo 9410  ;;   # 700 APT
        66) echo 66886 ;;   # AWS-3
        *)  return 1   ;;
    esac
}

# ---- EARFCN -> band + DL frequency (MHz) over standard E-UTRA DL ranges ----
# Prints: "<band> <freq_mhz>"  or  "? ?" if out of the known ranges.
# NOTE: scripts/cmas_common.sh holds the project's canonical EARFCN table
# (bands 1,2,3,4,5,7,8,12,13,14,17,20,25,26,28,66,71). This local copy mirrors
# it so the config/ scripts keep working standalone - keep the two in sync.
earfcn_info() {
    local n="$1"
    # band  Nlow  Nhigh  Flow(MHz)  Noffs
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
    local b lo hi flow noff
    while read -r b lo hi flow noff; do
        [ -z "$b" ] && continue
        if [ "$n" -ge "$lo" ] && [ "$n" -le "$hi" ]; then
            awk -v f="$flow" -v n="$n" -v o="$noff" \
                'BEGIN{ printf "%s %.1f\n", "'"$b"'", f + 0.1*(n-o) }'
            return 0
        fi
    done <<< "$table"
    echo "? ?"
}

apply_earfcn() {
    local n="$1" f changed=0
    for f in "${ENB_CONFS[@]}"; do
        if [ -f "$CONF_DIR/$f" ]; then
            sed -ri "s/^([[:space:]]*)dl_earfcn[[:space:]]*=[[:space:]]*[0-9]+.*/\1dl_earfcn = $n/" "$CONF_DIR/$f"
            changed=1
        fi
    done
    if [ -f "$CONF_DIR/$RR_CONF" ]; then
        sed -ri "s/^([[:space:]]*)dl_earfcn[[:space:]]*=[[:space:]]*[0-9]+;?.*/\1dl_earfcn = $n;/" "$CONF_DIR/$RR_CONF"
        changed=1
    fi
    [ "$changed" -eq 1 ]
}

# Apply an explicit EARFCN to all configs and print a summary.
apply_and_report() {
    local earfcn="$1" band freq
    read -r band freq <<< "$(earfcn_info "$earfcn")"

    if ! apply_earfcn "$earfcn"; then
        echo "Error: no config files found in $CONF_DIR" >&2
        return 1
    fi

    echo "Updated dl_earfcn -> $earfcn  (config dir: $CONF_DIR)"
    if [ "$band" != "?" ]; then
        echo "  Band $band FDD, DL ~ ${freq} MHz"
        echo "  HackRF path: hackrf_transfer -f $(awk -v m="$freq" 'BEGIN{printf "%.0f", m*1e6}')  (-s 11520000)"
    else
        echo "  (EARFCN outside the built-in table - verify band/frequency yourself)"
    fi
    echo
    echo "Restart the cell to apply:   cmas4g-stop && cmas4g-start"
    echo "Make sure the test handset supports this band, and stay inside the cage."
}

# Select by band number (preset EARFCN).
set_band() {
    local earfcn
    earfcn="$(band_earfcn "$1")" || {
        echo "Unknown band '$1'. Supported presets: 2 3 4 5 7 12 13 28 66" >&2
        echo "For an explicit EARFCN use: $0 earfcn <N>" >&2
        return 1
    }
    apply_and_report "$earfcn"
}

# Select by explicit EARFCN.
set_earfcn() {
    [[ "$1" =~ ^[0-9]+$ ]] || { echo "EARFCN must be a positive integer (got '$1')." >&2; return 1; }
    local band freq
    read -r band freq <<< "$(earfcn_info "$1")"
    if [ "$band" = "?" ]; then
        echo "EARFCN $1 is outside every known band range; not applied." >&2
        echo "Valid ranges (band: low-high): 1:0-599 2:600-1199 3:1200-1949 4:1950-2399" >&2
        echo "  5:2400-2649 7:2750-3449 8:3450-3799 12:5010-5179 13:5180-5279" >&2
        echo "  14:5280-5379 17:5730-5849 20:6150-6449 25:8040-8689 26:8690-9039" >&2
        echo "  28:9210-9659 66:66436-67335 71:68586-68935" >&2
        return 1
    fi
    apply_and_report "$1"
}

interactive() {
    echo "CMAS test cell - band / EARFCN switch"
    echo "  1) Band 2   EARFCN 650   (1935 MHz)  [default]"
    echo "  2) Band 3   EARFCN 1575  (1842.5 MHz)"
    echo "  3) Band 4   EARFCN 2175  (2132.5 MHz)"
    echo "  4) Band 5   EARFCN 2525  (881.5 MHz)"
    echo "  5) Band 7   EARFCN 3350  (2680 MHz)"
    echo "  6) Band 12  EARFCN 5095  (737.5 MHz)"
    echo "  7) Band 13  EARFCN 5230  (751 MHz)"
    echo "  8) Band 28  EARFCN 9410  (778 MHz)"
    echo "  9) Band 66  EARFCN 66886 (2155 MHz)"
    echo " 10) Custom EARFCN"
    read -rp "Select [1-10]: " choice
    case "$choice" in
        1) set_band 2 ;;
        2) set_band 3 ;;
        3) set_band 4 ;;
        4) set_band 5 ;;
        5) set_band 7 ;;
        6) set_band 12 ;;
        7) set_band 13 ;;
        8) set_band 28 ;;
        9) set_band 66 ;;
        10) read -rp "EARFCN: " n; set_earfcn "$n" ;;
        *) echo "Cancelled." ;;
    esac
}

case "${1:-}" in
    "")            interactive ;;
    earfcn|--earfcn) [ -n "${2:-}" ] || { echo "Usage: $0 earfcn <N>" >&2; exit 1; }; set_earfcn "$2" ;;
    -h|--help)     sed -n '2,20p' "$0" ;;
    *)             set_band "$1" ;;
esac
