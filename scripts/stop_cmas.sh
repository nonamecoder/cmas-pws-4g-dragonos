#!/bin/bash
#
# scripts/stop_cmas.sh - stop the CMAS-related processes this project started.
#
# Primary mechanism: the pidfiles start_cmas.sh records in /tmp/cmas4g_*.pid.
# A recorded pid is only killed when /proc/<pid>/cmdline still matches the
# expected program name, so a recycled pid belonging to someone else is never
# signalled. Only when a pidfile is missing/stale and a matching process is
# still alive does this fall back to pkill by exact process name (a warning
# is printed in that case, since that path can match srs* processes this
# project did not start). The ZMQ->HackRF bridge has no pidfile and is always
# matched by its script name.
#
# Usage: stop_cmas.sh [-h|--help]

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/cmas_common.sh"

case "${1:-}" in
    -h|--help)
        cat <<EOF
Usage: $(basename "$0")

Stop the CMAS/ETWS services (srsENB, srsEPC, hackrf_transfer, ZMQ bridge).
Kills the pids recorded in /tmp/cmas4g_*.pid first (verified against
/proc/<pid>/cmdline); pkill by exact process name is only a warned fallback.
EOF
        exit 0
        ;;
esac

require_root

log_cmd info "Stopping CMAS/ETWS services ..."

# kill_recorded PIDFILE PROGNAME
# Kill the pid recorded in PIDFILE, but only when /proc/<pid>/cmdline still
# mentions PROGNAME (guards against pid reuse). Returns 0 when the recorded
# process was signalled, 1 when the pidfile was missing/stale/mismatched.
kill_recorded() {
    local pidfile="$1" prog="$2" pid
    [ -f "$pidfile" ] || return 1
    pid="$(cat "$pidfile" 2>/dev/null)"
    case "$pid" in ''|*[!0-9]*) rm -f "$pidfile"; return 1 ;; esac
    if [ -r "/proc/$pid/cmdline" ] && tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -q "$prog"; then
        kill "$pid" 2>/dev/null || true
        return 0
    fi
    return 1
}

# stop_one PROGNAME PIDFILE
stop_one() {
    local prog="$1" pidfile="$2"
    if kill_recorded "$pidfile" "$prog"; then
        log_cmd info "$prog stopped via pidfile ($(basename "$pidfile"))."
    elif is_running "$prog"; then
        log_cmd warn "No valid pidfile for $prog; falling back to pkill -x (may match processes this project did not start)."
        pkill -x "$prog" 2>/dev/null || true
    fi
    rm -f "$pidfile"
}

# HackRF TX stage + bridge first (they sit on top of the eNB ZMQ port).
stop_one hackrf_transfer "$CMAS4G_PID_HACKRF"
pkill -f "zmq_to_hackrf_pipe.py" 2>/dev/null || true
sleep 1

stop_one srsenb "$CMAS4G_PID_ENB"
sleep 2
stop_one srsepc "$CMAS4G_PID_EPC"
sleep 1

# Force any survivors (same pidfile-first, warned-fallback order).
for spec in "hackrf_transfer:$CMAS4G_PID_HACKRF" "srsenb:$CMAS4G_PID_ENB" "srsepc:$CMAS4G_PID_EPC"; do
    prog="${spec%%:*}"; pidfile="${spec#*:}"
    if [ -f "$pidfile" ]; then
        pid="$(cat "$pidfile" 2>/dev/null)"
        case "$pid" in ''|*[!0-9]*) pid="" ;; esac
        if [ -n "$pid" ] && [ -r "/proc/$pid/cmdline" ] \
           && tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -q "$prog"; then
            kill -9 "$pid" 2>/dev/null || true
        fi
        rm -f "$pidfile"
    elif is_running "$prog"; then
        log_cmd warn "$prog survived; force-killing by name (pkill -9 -x)."
        pkill -9 -x "$prog" 2>/dev/null || true
    fi
done
pkill -9 -f "zmq_to_hackrf_pipe.py" 2>/dev/null || true

log_cmd ok "All CMAS services stopped."
