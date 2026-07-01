#!/bin/bash
#
# hackrf_tx.sh - HackRF transmit stage for the cmas-pws-4g-dragonos add-on.
#
# Streams the srsENB ZMQ baseband output to a HackRF One by running
# zmq_to_hackrf_pipe.py and piping its int8 I/Q into hackrf_transfer.
#
#   srsENB (ZMQ tx_port 2000) --> zmq_to_hackrf_pipe.py --> hackrf_transfer --> air
#
# This script drives ONLY the HackRF side; srsENB/srsEPC are expected to be
# running already (started by the project's scripts/ or bin/ commands with the
# config/enb_hackrf.conf profile).  It can be launched before or after srsENB -
# the bridge waits for the ZMQ port to appear.
#
# DragonOS defaults: PLMN 001-01, CMAS id 0x1112, base_srate 11.52e6,
# Band 2 EARFCN 650 => 1935.0 MHz downlink.
#
# Override via flags or environment variables:
#   FREQ_HZ  EARFCN  SRATE_HZ  TX_VGA_GAIN  AMP_ENABLE  ZMQ_TX_PORT  FIXED_SCALE
#
# FOR AUTHORIZED RESEARCH ONLY - transmit only inside a Faraday cage.
#
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BRIDGE="$SCRIPT_DIR/zmq_to_hackrf_pipe.py"

# ---- defaults (env-overridable) -------------------------------------------
EARFCN="${EARFCN:-650}"            # Band 2 default for this DragonOS box
FREQ_HZ="${FREQ_HZ:-}"             # if set, overrides the EARFCN-derived freq
SRATE_HZ="${SRATE_HZ:-11520000}"   # must match enb.conf base_srate
TX_VGA_GAIN="${TX_VGA_GAIN:-47}"   # HackRF TX VGA, 0-47 dB
AMP_ENABLE="${AMP_ENABLE:-1}"      # HackRF RF amp, 1=on 0=off
ZMQ_TX_PORT="${ZMQ_TX_PORT:-tcp://127.0.0.1:2000}"
FIXED_SCALE="${FIXED_SCALE:-0}"    # 0 = auto peak-normalise (default)
WAIT_ZMQ="${WAIT_ZMQ:-15}"          # seconds to wait for the ZMQ port

usage() {
    cat <<EOF
Usage: $(basename "$0") [options]

  -f, --freq HZ       TX frequency in Hz (overrides --earfcn)
  -e, --earfcn N      LTE downlink EARFCN -> frequency (default ${EARFCN})
  -s, --srate HZ      Sample rate, must match base_srate (default ${SRATE_HZ})
  -x, --gain DB       HackRF TX VGA gain 0-47 (default ${TX_VGA_GAIN})
  -a, --amp 0|1       HackRF RF amplifier (default ${AMP_ENABLE})
  -p, --port URI      srsENB ZMQ tx_port (default ${ZMQ_TX_PORT})
      --fixed-scale F Constant I/Q scale instead of auto peak (default off)
  -h, --help          Show this help

Supported EARFCN bands for auto-frequency: 1,2,3,4,5,7,8,12,13,25,66.
EOF
}

# 3GPP TS 36.101 Table 5.7.3-1 : downlink EARFCN -> frequency in Hz.
earfcn_to_hz() {
    local n="$1"
    awk -v n="$n" 'BEGIN{
        # band: low(MHz) noffs nmin nmax
        nb=split("1 2110 0 0 599;2 1930 600 600 1199;3 1805 1200 1200 1949;\
4 2110 1950 1950 2399;5 869 2400 2400 2649;7 2620 2750 2750 3449;\
8 925 3450 3450 3799;12 729 5010 5010 5179;13 746 5180 5180 5279;\
25 1930 8040 8040 8689;66 2110 66436 66436 67335", rows, ";");
        for(i=1;i<=nb;i++){
            split(rows[i], f, " ");
            if(n>=f[4] && n<=f[5]){
                printf "%.0f", (f[2] + 0.1*(n - f[3])) * 1e6;
                exit 0;
            }
        }
        exit 1;
    }'
}

# ---- parse args -----------------------------------------------------------
while [ $# -gt 0 ]; do
    case "$1" in
        -f|--freq)        FREQ_HZ="$2"; shift 2;;
        -e|--earfcn)      EARFCN="$2"; FREQ_HZ=""; shift 2;;
        -s|--srate)       SRATE_HZ="$2"; shift 2;;
        -x|--gain)        TX_VGA_GAIN="$2"; shift 2;;
        -a|--amp)         AMP_ENABLE="$2"; shift 2;;
        -p|--port)        ZMQ_TX_PORT="$2"; shift 2;;
        --fixed-scale)    FIXED_SCALE="$2"; shift 2;;
        -h|--help)        usage; exit 0;;
        *) echo -e "${RED}[!] Unknown option: $1${NC}"; usage; exit 1;;
    esac
done

# Resolve frequency from EARFCN if not explicitly given.
if [ -z "$FREQ_HZ" ]; then
    if ! FREQ_HZ="$(earfcn_to_hz "$EARFCN")" || [ -z "$FREQ_HZ" ]; then
        echo -e "${RED}[!] EARFCN ${EARFCN} not in built-in band table; pass -f <Hz>.${NC}"
        exit 1
    fi
fi

# ---- preflight ------------------------------------------------------------
if [ ! -f "$BRIDGE" ]; then
    echo -e "${RED}[!] Bridge not found: $BRIDGE${NC}"; exit 1
fi
if ! command -v hackrf_transfer >/dev/null 2>&1; then
    echo -e "${RED}[!] hackrf_transfer not found in PATH${NC}"; exit 1
fi
if ! command -v python3 >/dev/null 2>&1; then
    echo -e "${RED}[!] python3 not found in PATH${NC}"; exit 1
fi
if ! hackrf_info >/dev/null 2>&1; then
    echo -e "${RED}[!] HackRF not detected (hackrf_info failed).${NC}"
    echo -e "${YELLOW}    Check USB, run as root or add yourself to plugdev.${NC}"
    exit 1
fi

# Wait (best effort) for srsENB to bind the ZMQ port.
zmq_listening() { ss -tlnH 2>/dev/null | grep -q ':2000[[:space:]]'; }
if ! zmq_listening; then
    echo -e "${YELLOW}[*] Waiting up to ${WAIT_ZMQ}s for srsENB ZMQ port 2000 ...${NC}"
    for _ in $(seq 1 "$WAIT_ZMQ"); do
        zmq_listening && break
        sleep 1
    done
    zmq_listening || echo -e "${YELLOW}[!] ZMQ port 2000 not up yet; bridge will keep retrying.${NC}"
fi

FREQ_MHZ="$(awk -v f="$FREQ_HZ" 'BEGIN{printf "%.3f", f/1e6}')"
SRATE_MHZ="$(awk -v f="$SRATE_HZ" 'BEGIN{printf "%.3f", f/1e6}')"

echo -e "${CYAN}===============================================================${NC}"
echo -e "${CYAN}  HackRF TX : ${FREQ_MHZ} MHz (EARFCN ${EARFCN})  |  ${SRATE_MHZ} Msps${NC}"
echo -e "${CYAN}  TX VGA ${TX_VGA_GAIN} dB  |  RF amp ${AMP_ENABLE}  |  ZMQ ${ZMQ_TX_PORT}${NC}"
echo -e "${CYAN}===============================================================${NC}"
echo -e "${YELLOW}  Faraday cage REQUIRED. Authorized research use only.${NC}"

# ---- cleanup --------------------------------------------------------------
cleanup() {
    echo -e "\n${YELLOW}[*] Stopping HackRF transmit ...${NC}"
    pkill -x hackrf_transfer 2>/dev/null || true
    pkill -f "zmq_to_hackrf_pipe.py" 2>/dev/null || true
    echo -e "${GREEN}[+] HackRF TX stopped${NC}"
}
trap cleanup EXIT INT TERM

# ---- run ------------------------------------------------------------------
echo -e "${GREEN}[+] Starting bridge -> hackrf_transfer (Ctrl+C to stop)${NC}"
set -o pipefail
python3 "$BRIDGE" --port "$ZMQ_TX_PORT" --sample-rate "$SRATE_HZ" \
        --fixed-scale "$FIXED_SCALE" \
    | hackrf_transfer -t - -f "$FREQ_HZ" -s "$SRATE_HZ" \
        -x "$TX_VGA_GAIN" -a "$AMP_ENABLE"
