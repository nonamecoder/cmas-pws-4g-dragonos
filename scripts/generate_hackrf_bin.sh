#!/bin/bash
#
# scripts/generate_hackrf_bin.sh - generate a HackRF-playable .bin file from srsENB ZMQ output
#
# Captures the baseband I/Q that srsENB emits over its ZMQ tx_port and writes it
# to /usr/src/cmas-pws-4g-dragonos/hackrf-tx-files/ as an int8 interleaved .bin
# file, ready for hackrf_transfer -t <file> -s <rate> -f <freq> ... -R.
#
# A JSON sidecar is written next to the .bin with the cell parameters so the
# transmit script can pick the right frequency/sample-rate automatically.
#
# Usage:
#   generate_hackrf_bin.sh                    # interactive prompt
#   generate_hackrf_bin.sh "message text"     # use given message, default 30s
#   generate_hackrf_bin.sh "message text" 30  # explicit duration
#
# Run as root (re-execs with sudo if needed).

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
source "$PROJECT_ROOT/scripts/cmas_common.sh"

TX_DIR="$PROJECT_ROOT/hackrf-tx-files"
DEFAULT_SECONDS=30
DEFAULT_SAMPLE_RATE=11520000
# Baseband amplification factor for the ZMQ->int8 bridge.  The default 80
# drives the HackRF DAC close to saturation, matching the amplitude/power of
# the original known-good cmas_30sec.bin capture.  Lower = cleaner, weaker;
# higher = more saturated, stronger.
DEFAULT_FIXED_SCALE="${CMAS4G_HACKRF_FIXED_SCALE:-80}"
# Number of times to tile the trimmed capture for loop replay.  A larger
# value reduces how often the loop boundary occurs, which makes camping and
# CMAS decoding much more reliable.  4x turns a 30 s capture into ~120 s.
DEFAULT_LOOP_COPIES="${CMAS4G_HACKRF_LOOP_COPIES:-4}"

usage() {
    cat <<EOF
Usage: $(basename "$0") [options] ["message"] [seconds]

Generate a HackRF-playable .bin file from the current srsENB ZMQ output.
The file is saved to $TX_DIR/ with a JSON sidecar containing cell params.

Options:
  --serial N           Use a specific 16-bit CMAS serial (decimal or 0x...).
                       If omitted, the serial is auto-advanced.

Positional:
  message    CMAS warning message (defaults to current config)
  seconds    capture duration, default $DEFAULT_SECONDS

Environment:
  CMAS4G_HACKRF_FIXED_SCALE   baseband scale (default $DEFAULT_FIXED_SCALE)
  CMAS4G_HACKRF_LOOP_COPIES   loop tiling factor (default $DEFAULT_LOOP_COPIES)

Examples:
  $(basename "$0")
  $(basename "$0") "DEFCON IS CANCELLED!"
  $(basename "$0") "TEST ALERT MESSAGE" 30
  $(basename "$0") --serial 0x1234 "CUSTOM MESSAGE" 30
  CMAS4G_HACKRF_LOOP_COPIES=1 $(basename "$0") "NO TILING" 30
EOF
}

# Re-exec under sudo if not root.
if [ "$(id -u)" -ne 0 ]; then
    exec sudo -E "$0" "$@"
fi

# ---- parse args ------------------------------------------------------------
MSG=""
SECONDS_ARG=""
SERIAL_ARG=""
while [ $# -gt 0 ]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --serial)
            shift
            if [ $# -eq 0 ]; then
                log_cmd err "--serial requires a value"
                usage >&2; exit 2
            fi
            SERIAL_ARG="$1"
            shift ;;
        --serial=*) SERIAL_ARG="${1#*=}"; shift ;;
        *)
            if [ -z "$MSG" ]; then
                MSG="$1"
            elif [ -z "$SECONDS_ARG" ]; then
                SECONDS_ARG="$1"
            else
                log_cmd err "Too many arguments"
                usage >&2; exit 2
            fi
            shift ;;
    esac
done

[ -z "$MSG" ] && MSG="$(get_msg)"
[ -z "$SECONDS_ARG" ] && SECONDS_ARG="$DEFAULT_SECONDS"

if [[ ! "$SECONDS_ARG" =~ ^[0-9]+$ ]] || [ "$SECONDS_ARG" -lt 1 ]; then
    log_cmd err "Seconds must be a positive integer (got '$SECONDS_ARG')"
    exit 2
fi
SECONDS_ARG=$((10#$SECONDS_ARG))

if ! validate_alert_msg "$MSG"; then
    exit 1
fi

mkdir -p "$TX_DIR"

# Update message if it changed.
if [ "$MSG" != "$(get_msg)" ]; then
    log_cmd info "Setting CMAS message to: $MSG"
    set_msg "$MSG"
fi

msgid="$(get_msg_id)"

# Use the requested serial, or advance to the next serial number for this alert
# type so the generated file is not ignored by phones that have already seen
# the current serial.
if [ -n "$SERIAL_ARG" ]; then
    # Normalize 0xABC or decimal to a 16-bit integer string.
    custom_serial="$(printf '%d' "$SERIAL_ARG" 2>/dev/null)" || {
        log_cmd err "Invalid serial number: $SERIAL_ARG"
        exit 2
    }
    if [ "$custom_serial" -lt 0 ] || [ "$custom_serial" -gt 65535 ]; then
        log_cmd err "Serial number must be between 0 and 65535 (got $SERIAL_ARG)"
        exit 2
    fi
    set_serial "$custom_serial"
    log_cmd info "Using custom serial: $(printf '0x%04X' "$custom_serial")"
else
    next_serial="$(serial_next "$msgid" 2>/dev/null)"
    if [ -n "$next_serial" ]; then
        set_serial "$next_serial"
        log_cmd info "Advanced serial to: $(printf '0x%04X' "$next_serial")"
    fi
fi
msgid_dec=$((msgid))
msgid_hex=$(printf '0x%04X' "$msgid_dec")
plmn="$(get_mcc)-$(get_mnc)"
earfcn="$(get_earfcn)"
band="$(earfcn_band "$earfcn" 2>/dev/null || echo '?')"
freq_hz="$(earfcn_to_hz "$earfcn" 2>/dev/null || echo '')"
ts="$(date +%Y%m%d_%H%M%S)"
serial="$(get_serial)"

# Sanitize a short message snippet for the filename.
snippet="$(echo "$MSG" | tr -cs '[:alnum:]' '_' | cut -c1-30 | sed 's/_$//')"
basename="cmas4g_${plmn}_${band}_${earfcn}_${msgid_hex}_${serial}_${ts}_${snippet}"
basepath="$TX_DIR/$basename"
RAW_BIN_FILE="${basepath}_raw.bin"
BIN_FILE="${basepath}.bin"
META_FILE="${basepath}.json"

BRIDGE="$PROJECT_ROOT/hackrf/zmq_to_hackrf_pipe.py"
FIX_BIN="$PROJECT_ROOT/hackrf/fix_bin_for_loop.py"
[ -f "$BRIDGE" ] || { log_cmd err "Bridge not found: $BRIDGE"; exit 1; }
[ -f "$FIX_BIN" ] || { log_cmd err "Loop-fix helper not found: $FIX_BIN"; exit 1; }

log_cmd info "Generating HackRF .bin file"
log_cmd info "  Raw capture:  $RAW_BIN_FILE"
log_cmd info "  Loop-ready:   $BIN_FILE"
log_cmd info "  Duration:     ${SECONDS_ARG}s"
log_cmd info "  Loop copies:  $DEFAULT_LOOP_COPIES"
log_cmd info "  PLMN:     $plmn"
log_cmd info "  Band:     $band / EARFCN $earfcn"
log_cmd info "  Freq:     ${freq_hz:-unknown} Hz"
log_cmd info "  Message:  \"$MSG\""
log_cmd info "  Message ID: $msgid"
log_cmd info "  Serial:   $serial"

# Stop anything already running.
"$STOP_CMAS" >/dev/null 2>&1 || true
sleep 1

# Start EPC.
( cd "$CONFIG_DIR" && srsepc epc.conf > "$LOG_DIR/cmas_epc.log" 2>&1 & echo $! > "$CMAS4G_PID_EPC" )
sleep 3
if ! is_running srsepc; then
    log_cmd err "srsEPC failed to start; see $LOG_DIR/cmas_epc.log"
    tail -n 10 "$LOG_DIR/cmas_epc.log" 2>/dev/null || true
    "$STOP_CMAS" >/dev/null 2>&1 || true
    exit 1
fi

# Start ENB in ZMQ mode.
( cd "$CONFIG_DIR" && srsenb enb_hackrf.conf > "$LOG_DIR/cmas_enb.log" 2>&1 & echo $! > "$CMAS4G_PID_ENB" )
sleep 5
if ! is_running srsenb; then
    log_cmd err "srsENB failed to start in ZMQ mode; see $LOG_DIR/cmas_enb.log"
    tail -n 10 "$LOG_DIR/cmas_enb.log" 2>/dev/null || true
    "$STOP_CMAS" >/dev/null 2>&1 || true
    exit 1
fi

log_cmd info "Capturing ${SECONDS_ARG}s of ZMQ I/Q (baseband scale=${DEFAULT_FIXED_SCALE}) ..."
if ! timeout "$((SECONDS_ARG + 15))" python3 "$BRIDGE" \
    --port tcp://127.0.0.1:2000 \
    --sample-rate "$DEFAULT_SAMPLE_RATE" \
    -o "$RAW_BIN_FILE" \
    --max-seconds "$SECONDS_ARG" \
    --peak 127 \
    --fixed-scale "$DEFAULT_FIXED_SCALE" \
    --progress; then
    log_cmd err "Capture failed or timed out"
    "$STOP_CMAS" >/dev/null 2>&1 || true
    rm -f "$RAW_BIN_FILE" "$BIN_FILE" "$META_FILE"
    exit 1
fi

"$STOP_CMAS" >/dev/null 2>&1 || true

if [ ! -f "$RAW_BIN_FILE" ]; then
    log_cmd err "No output file produced"
    exit 1
fi

# Trim leading/trailing silence, align to whole radio frames, and tile so the
# loop boundary is clean and occurs less often.  This is what makes recorded
# replay behave like the continuous live ZMQ pipe.
log_cmd info "Post-processing: trimming silence and tiling ${DEFAULT_LOOP_COPIES}x for loop replay ..."
if ! python3 "$FIX_BIN" "$RAW_BIN_FILE" "$BIN_FILE" \
    --sample-rate "$DEFAULT_SAMPLE_RATE" \
    --frame-ms 10.0 \
    --copies "$DEFAULT_LOOP_COPIES"; then
    log_cmd err "Loop-fix post-processing failed; raw capture kept at $RAW_BIN_FILE"
    rm -f "$BIN_FILE" "$META_FILE"
    exit 1
fi

# Final loop-ready duration may differ slightly from the requested capture time
# because silence is trimmed to whole radio-frame boundaries.
FINAL_DURATION=$(python3 - "$BIN_FILE" "$DEFAULT_SAMPLE_RATE" <<'PYEOF'
import os, sys
size = os.path.getsize(sys.argv[1])
print("%.3f" % (size / 2 / float(sys.argv[2])))
PYEOF
)

# Write metadata sidecar.
python3 - "$MSG" "$plmn" "$(get_mcc)" "$(get_mnc)" "$band" "$earfcn" "${freq_hz:-null}" \
    "$DEFAULT_SAMPLE_RATE" "$FINAL_DURATION" "$msgid" "$serial" "$DEFAULT_FIXED_SCALE" \
    "$DEFAULT_LOOP_COPIES" "$BIN_FILE" "$META_FILE" <<'PYEOF'
import json, sys, datetime
msg, plmn, mcc, mnc, band, earfcn, freq_hz, srate, seconds, msgid, serial, fixed_scale, loop_copies, bin_path, meta_path = sys.argv[1:]
try:
    freq_val = int(freq_hz)
except Exception:
    freq_val = None
meta = {
    "generated_at": datetime.datetime.now(datetime.timezone.utc).isoformat().replace("+00:00", "Z"),
    "plmn": plmn,
    "mcc": mcc,
    "mnc": mnc,
    "band": band,
    "earfcn": int(earfcn),
    "dl_freq_hz": freq_val,
    "sample_rate_hz": int(srate),
    "duration_seconds": float(seconds),
    "loop_copies": int(loop_copies),
    "message_id": msgid,
    "serial": serial,
    "fixed_scale": float(fixed_scale),
    "message": msg,
    "bin_file": bin_path,
}
with open(meta_path, "w") as f:
    json.dump(meta, f, indent=2)
PYEOF

# Report.
size=$(stat -c%s "$BIN_FILE" 2>/dev/null || stat -f%z "$BIN_FILE" 2>/dev/null)
samples=$((size / 2))
duration=$(awk -v s="$samples" -v sr="$DEFAULT_SAMPLE_RATE" 'BEGIN{printf "%.1f", s/sr}')
raw_size=$(stat -c%s "$RAW_BIN_FILE" 2>/dev/null || stat -f%z "$RAW_BIN_FILE" 2>/dev/null)

log_cmd ok "Saved raw capture: $RAW_BIN_FILE (${raw_size} bytes)"
log_cmd ok "Saved loop-ready:  $BIN_FILE"
log_cmd ok "Saved metadata:    $META_FILE"
log_cmd ok "Size: $size bytes, Duration: ${duration}s (int8 I/Q at ${DEFAULT_SAMPLE_RATE} Hz, ${DEFAULT_LOOP_COPIES}x tiled)"
log_cmd info "Transmit with: $(basename "$0" | sed 's/generate/transmit/') \"$BIN_FILE\""
