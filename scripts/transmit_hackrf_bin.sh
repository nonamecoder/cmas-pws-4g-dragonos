#!/bin/bash
#
# scripts/transmit_hackrf_bin.sh - transmit a pre-generated HackRF .bin file in a loop
#
# Reads the JSON sidecar next to the .bin for frequency/sample-rate, then runs
# hackrf_transfer with the file on repeat (-R).
#
# Usage:
#   transmit_hackrf_bin.sh                       # interactive: list files in TX_DIR
#   transmit_hackrf_bin.sh <file.bin>            # transmit given file
#   transmit_hackrf_bin.sh <file.bin> -f <Hz>    # override TX frequency
#   transmit_hackrf_bin.sh <file.bin> -s <Hz>    # override sample rate
#   transmit_hackrf_bin.sh <file.bin> -x <dB>    # override TX VGA gain
#
# Run as root (re-execs with sudo if needed).

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"
source "$PROJECT_ROOT/scripts/cmas_common.sh"

TX_DIR="$PROJECT_ROOT/hackrf-tx-files"
DEFAULT_GAIN=47
DEFAULT_AMP=1

usage() {
    cat <<EOF
Usage: $(basename "$0") [file.bin] [-f Hz] [-s Hz] [-x dB]

Transmit a pre-generated HackRF .bin file in a loop.
Without arguments, lists the files in $TX_DIR and prompts.

  file.bin    Path to the int8 I/Q .bin file (sidecar .json is read if present)
  -f Hz       Override TX carrier frequency (default from .json or current EARFCN)
  -s Hz       Override sample rate (default from .json or 11520000)
  -x dB       Override HackRF TX VGA gain (default $DEFAULT_GAIN)
  -y          Skip Faraday-cage confirmation (set CMAS_ASSUME_CAGE=1)
  -h          Show this help
EOF
}

# Re-exec under sudo if not root.
if [ "$(id -u)" -ne 0 ]; then
    exec sudo -E "$0" "$@"
fi

# ---- parse args ------------------------------------------------------------
FILE=""
FREQ_OVERRIDE=""
SRATE_OVERRIDE=""
GAIN_OVERRIDE=""
ASSUME_CAGE="${CMAS_ASSUME_CAGE:-0}"
while [ $# -gt 0 ]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        -f) FREQ_OVERRIDE="$2"; shift 2 ;;
        -s) SRATE_OVERRIDE="$2"; shift 2 ;;
        -x) GAIN_OVERRIDE="$2"; shift 2 ;;
        -y) ASSUME_CAGE=1; shift ;;
        -*)
            if [ -z "$FILE" ] && [ -f "$1" ]; then
                FILE="$1"; shift
            else
                log_cmd err "Unknown option: $1"; usage >&2; exit 2
            fi ;;
        *)
            if [ -z "$FILE" ]; then
                FILE="$1"; shift
            else
                log_cmd err "Too many arguments"; usage >&2; exit 2
            fi ;;
    esac
done

# ---- interactive file picker -----------------------------------------------
if [ -z "$FILE" ]; then
    mkdir -p "$TX_DIR"
    # Skip raw captures (_raw.bin); present only the loop-ready/tilled files.
    mapfile -t files < <(ls -1 "$TX_DIR"/*.bin 2>/dev/null | grep -v '_raw\.bin$')
    if [ ${#files[@]} -eq 0 ]; then
        log_cmd err "No loop-ready .bin files in $TX_DIR. Generate one first with cmas4g-generate-bin."
        exit 1
    fi
    echo "Available HackRF transmit files:"
    i=1
    for f in "${files[@]}"; do
        meta="${f%.bin}.json"
        name="$(basename "$f")"
        file_size=$(stat -c%s "$f" 2>/dev/null || stat -f%z "$f" 2>/dev/null)
        dur=$(awk -v sz="$file_size" 'BEGIN{printf "%.1f", sz/2/11.52e6}')
        printf "  %2d) %s  (%.1f s)\n" "$i" "$name" "$dur"
        if [ -f "$meta" ]; then
            python3 - "$meta" <<'PYEOF'
import json, sys
try:
    with open(sys.argv[1]) as f: m=json.load(f)
    fs = m.get('fixed_scale', 'auto')
    copies = m.get('loop_copies', 1)
    loop_tag = f"loop {copies}x" if copies > 1 else "single"
    print(f"      PLMN {m.get('plmn','?')} | Band {m.get('band','?')} | EARFCN {m.get('earfcn','?')} | scale={fs} | {loop_tag} | {m.get('message_id','?')} | {m.get('message','')[:40]}")
except Exception as e:
    print(f"      (metadata unreadable: {e})")
PYEOF
        fi
        i=$((i + 1))
    done
    read -rp "Select file number: " sel
    if [[ ! "$sel" =~ ^[0-9]+$ ]] || [ "$sel" -lt 1 ] || [ "$sel" -gt ${#files[@]} ]; then
        log_cmd err "Invalid selection"
        exit 1
    fi
    FILE="${files[$((sel - 1))]}"
fi

# Resolve relative paths against TX_DIR.
[ -f "$FILE" ] || FILE="$TX_DIR/$FILE"
if [ ! -f "$FILE" ]; then
    log_cmd err "File not found: $FILE"
    exit 1
fi

META="${FILE%.bin}.json"
if [ -f "$META" ]; then
    freq_hz="$(python3 - "$META" <<'PYEOF'
import json, sys
with open(sys.argv[1]) as f: m=json.load(f)
print(m.get('dl_freq_hz') or '')
PYEOF
)"
    srate_hz="$(python3 - "$META" <<'PYEOF'
import json, sys
with open(sys.argv[1]) as f: m=json.load(f)
print(m.get('sample_rate_hz') or '')
PYEOF
)"
    meta_msg="$(python3 - "$META" <<'PYEOF'
import json, sys
with open(sys.argv[1]) as f: m=json.load(f)
fs = m.get('fixed_scale', 'auto')
print(f"PLMN {m.get('plmn','?')} | Band {m.get('band','?')} | EARFCN {m.get('earfcn','?')} | scale={fs} | {m.get('message_id','?')} | serial {m.get('serial','?')} | {m.get('message','')}")
PYEOF
)"
else
    freq_hz=""
    srate_hz=""
    meta_msg="(no metadata sidecar)"
fi

[ -n "$FREQ_OVERRIDE" ] && freq_hz="$FREQ_OVERRIDE"
[ -n "$SRATE_OVERRIDE" ] && srate_hz="$SRATE_OVERRIDE"

# Default frequency from current EARFCN if still empty.
if [ -z "$freq_hz" ]; then
    earfcn="$(get_earfcn)"
    freq_hz="$(earfcn_to_hz "$earfcn" 2>/dev/null || echo '')"
    log_cmd warn "No frequency in metadata; using current EARFCN $earfcn -> ${freq_hz:-unknown}"
fi
[ -z "$srate_hz" ] && srate_hz="11520000"
gain="${GAIN_OVERRIDE:-$DEFAULT_GAIN}"

if [ -z "$freq_hz" ]; then
    log_cmd err "Could not determine TX frequency. Pass -f <Hz> or ensure metadata exists."
    exit 1
fi

log_cmd info "Transmitting HackRF .bin file"
log_cmd info "  File:   $FILE"
log_cmd info "  Meta:   $meta_msg"
log_cmd info "  Freq:   $freq_hz Hz"
log_cmd info "  SRate:  $srate_hz Hz"
log_cmd info "  Gain:   $gain dB"
log_cmd info "  Mode:   loop (-R)"

safety_banner
if [ "$ASSUME_CAGE" -ne 1 ] && ! confirm_transmit 0; then
    log_cmd info "Transmit aborted."
    exit 0
fi

# Make sure no other cmas processes are using the air.
"$STOP_CMAS" >/dev/null 2>&1 || true

freq_mhz=$(awk -v f="$freq_hz" 'BEGIN{printf "%.3f", f/1e6}')
log_cmd ok "On air at ${freq_mhz} MHz. Press Ctrl+C to stop."
exec hackrf_transfer -t "$FILE" -f "$freq_hz" -s "$srate_hz" -x "$gain" -a "$DEFAULT_AMP" -R
