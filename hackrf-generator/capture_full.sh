#!/bin/bash
# All-in-one CMAS signal capture script
# Automatically starts srsENB, captures signal to .bin file, stops everything

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

# Defaults
DURATION=${1:-2}
OUTPUT_FILE=${2:-"cmas_signal.bin"}
FREQ_MHZ=${3:-1952}
TX_GAIN=${4:-47}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CAPTURE_SCRIPT="$SCRIPT_DIR/capture_signal.py"

show_help() {
    echo "CMAS Signal Capture Tool"
    echo ""
    echo "Usage: $0 [duration] [output_file] [freq_mhz] [tx_gain]"
    echo ""
    echo "Arguments:"
    echo "  duration     Capture time in seconds (default: 2, recommended: 2-3)"
    echo "  output_file  Output filename (default: cmas_signal.bin)"
    echo "  freq_mhz     Frequency in MHz (default: 1952 = Band 2)"
    echo "  tx_gain      TX gain (default: 47, max: 47)"
    echo ""
    echo "Examples:"
    echo "  $0                          # 2 sec capture, Band 2"
    echo "  $0 3 alert.bin              # 3 sec capture to alert.bin"
    echo "  $0 3 alert.bin 2110 40      # 3 sec, Band 4, 40dB gain"
    echo ""
    echo "File sizes:"
    echo "  1 second  ≈ 23 MB"
    echo "  2 seconds ≈ 46 MB  ← Recommended"
    echo "  3 seconds ≈ 69 MB  ← Safe for all phones"
}

if [ "$1" == "-h" ] || [ "$1" == "--help" ]; then
    show_help
    exit 0
fi

echo -e "${CYAN}═══════════════════════════════════════════════════════${NC}"
echo -e "${CYAN}  CMAS Signal Capture Tool${NC}"
echo -e "${CYAN}═══════════════════════════════════════════════════════${NC}"
echo ""
echo "  Duration:  ${DURATION} seconds"
echo "  Output:    ${OUTPUT_FILE}"
echo "  Frequency: ${FREQ_MHZ} MHz"
echo "  TX Gain:   ${TX_GAIN} dB"
echo "  Expected:  ~$(echo "$DURATION * 23" | bc) MB"
echo ""

# Check if srsENB is already running
if pgrep -x srsenb > /dev/null; then
    echo -e "${YELLOW}[!] srsENB is already running${NC}"
    echo "    Stop it first with: sudo pkill -x srsenb srsepc"
    exit 1
fi

# Check for capture script
if [ ! -f "$CAPTURE_SCRIPT" ]; then
    echo -e "${RED}[!] Capture script not found: $CAPTURE_SCRIPT${NC}"
    exit 1
fi

# Map frequency to EARFCN
case $FREQ_MHZ in
    1952) EARFCN=650 ;;   # Band 2
    2110) EARFCN=2000 ;;  # Band 4
    729)  EARFCN=5170 ;;  # Band 12
    *)    EARFCN=650 ;;   # Default Band 2
esac

echo -e "${YELLOW}[*] Setting up temporary config...${NC}"

# Create temp config dir
TMPDIR=$(mktemp -d)
trap "rm -rf $TMPDIR" EXIT

# Get current settings from real config
CONFIG_DIR="/root/cmas_config"
SIB_CONF="$CONFIG_DIR/sib.conf"
EPC_CONF="$CONFIG_DIR/epc.conf"

MCC=$(grep "^mcc" "$CONFIG_DIR/enb.conf" | head -1 | sed 's/.*= //' | tr -d ' ')
MNC=$(grep "^mnc" "$CONFIG_DIR/enb.conf" | head -1 | sed 's/.*= //' | tr -d ' ')

cp "$SIB_CONF" "$TMPDIR/sib.conf"

# Create ZMQ eNB config
cat > "$TMPDIR/enb.conf" << EOF
[enb]
enb_id = 0x19B
mcc = ${MCC:-404}
mnc = ${MNC:-20}
mme_addr = 127.0.0.1
gtp_bind_addr = 127.0.0.1
s1c_bind_addr = 127.0.0.1
s1c_bind_port = 0
n_prb = 25
tm = 1
nof_ports = 1

[enb_files]
sib_config = $TMPDIR/sib.conf
rr_config = /root/.config/srsran/rr.conf
rb_config = /root/.config/srsran/rb.conf

[rf]
dl_earfcn = $EARFCN
tx_gain = 80
rx_gain = 20
device_name = zmq
device_args = tx_port=tcp://127.0.0.1:2000,base_srate=11.52e6

[pcap]
enable = false

[log]
all_level = warning
filename = /tmp/enb_capture.log

[gui]
enable = false
EOF

echo -e "${YELLOW}[*] Starting EPC (Core Network)...${NC}"
cd "$CONFIG_DIR"
srsepc "$EPC_CONF" > /tmp/epc_capture.log 2>&1 &
EPC_PID=$!
sleep 3

if ! pgrep -x srsepc > /dev/null; then
    echo -e "${RED}[!] EPC failed to start${NC}"
    exit 1
fi

echo -e "${GREEN}[+] EPC running (PID: $EPC_PID)${NC}"

echo -e "${YELLOW}[*] Starting srsENB with ZMQ output...${NC}"
srsenb "$TMPDIR/enb.conf" > /tmp/enb_capture_output.log 2>&1 &
ENB_PID=$!
sleep 5

# Wait for ZMQ port
RETRIES=0
while ! ss -tlnp 2>/dev/null | grep -q "127.0.0.1:2000"; do
    RETRIES=$((RETRIES + 1))
    if [ $RETRIES -gt 10 ]; then
        echo -e "${RED}[!] srsENB failed to bind ZMQ port${NC}"
        echo "    Check log: tail /tmp/enb_capture_output.log"
        kill $EPC_PID 2>/dev/null || true
        exit 1
    fi
    sleep 1
done

echo -e "${GREEN}[+] srsENB ready (PID: $ENB_PID)${NC}"
echo ""

# Start capture in background
echo -e "${YELLOW}[*] Starting capture for ${DURATION} seconds...${NC}"
python3 "$CAPTURE_SCRIPT" -o "$OUTPUT_FILE" -d "$DURATION" &
CAPTURE_PID=$!

# Wait for capture to complete
wait $CAPTURE_PID
CAPTURE_STATUS=$?

echo ""
echo -e "${YELLOW}[*] Stopping services...${NC}"

# Stop everything
pkill -x srsenb 2>/dev/null || true
pkill -x srsepc 2>/dev/null || true
sleep 1
pkill -9 -x srsenb 2>/dev/null || true
pkill -9 -x srsepc 2>/dev/null || true

echo -e "${GREEN}[+] Services stopped${NC}"
echo ""

# Check if file was created
if [ -f "$OUTPUT_FILE" ]; then
    FILESIZE=$(ls -lh "$OUTPUT_FILE" | awk '{print $5}')
    echo -e "${GREEN}═══════════════════════════════════════════════════════${NC}"
    echo -e "${GREEN}  CAPTURE COMPLETE${NC}"
    echo -e "${GREEN}═══════════════════════════════════════════════════════${NC}"
    echo ""
    echo "  File: $(realpath "$OUTPUT_FILE")"
    echo "  Size: $FILESIZE"
    echo ""
    echo "  Recipient one-liner:"
    echo "  ${CYAN}hackrf_transfer -t $(basename "$OUTPUT_FILE") -f ${FREQ_MHZ}000000 -s 11520000 -x ${TX_GAIN} -a 1 -R${NC}"
    echo ""
    echo "  Change frequency as needed:"
    echo "    Band 2 (1900MHz): -f 1952000000"
    echo "    Band 4 (AWS):     -f 2110000000"
    echo "    Band 12 (700MHz): -f 729000000"
    echo ""
    echo "  Optional: Compress for sharing"
    echo "    gzip -k $OUTPUT_FILE"
    echo "    # Recipient: gunzip -c ${OUTPUT_FILE}.gz | hackrf_transfer -t - -f ${FREQ_MHZ}000000 -s 11520000 -x ${TX_GAIN} -a 1 -R"
else
    echo -e "${RED}[!] Capture failed - output file not created${NC}"
    exit 1
fi
