#!/bin/bash
# tests/test_ux_safety.sh - UX/safety contract for cmas-pws-4g-dragonos:
#   - every bin/cmas4g-* command prints usage and exits 0 on --help
#   - the RF confirmation gate (TTY "YES", -y, CMAS_ASSUME_CAGE=1, and the
#     non-interactive refusal) in scripts/start_cmas.sh / cmas_common.sh
#   - scripts/verify_cmas.sh exit-code logic against a temp broken tree
#   - the clock-source rewrite (set_clock/get_clock) on a temp config
#   - the capture default path (/tmp/cmas4g_capture_Ns.bin) in cmas4g-menu.sh
#   - alert-message validation (validate_alert_msg: >93 chars and non-GSM-7
#     hard rejects) and update_alert.sh behaviour on a temp tree
#   - EARFCN range validation (earfcn_valid) in the menu and switch_band.sh
#   - ZMQ-only software mode: hackrf_tx_state decision logic and
#     verify_cmas.sh behaviour against a fake hackrf-profile cell
# Nothing here starts a cell or touches RF hardware; temp copies only.
# Run standalone or via tests/run-tests.sh.

set -u
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
source "$CMAS_ROOT/scripts/cmas_common.sh"

# test_config.sh (when aggregated) re-points these at a temp dir; restore the
# live-tree paths for this suite's read-only checks.
CONFIG_DIR="$CFG_DIR"
ENB_USRP_CONF="$CFG_DIR/enb_usrp.conf"
ENB_HACKRF_CONF="$CFG_DIR/enb_hackrf.conf"
SIB_CONF="$CFG_DIR/sib.conf"
EPC_CONF="$CFG_DIR/epc.conf"

# -------- --help everywhere --------------------------------------------------
section "--help on every cmas4g-* command"

for w in cmas4g-menu cmas4g-start cmas4g-stop cmas4g-restart cmas4g-verify cmas4g-test; do
    f="$CMAS_ROOT/bin/$w"
    if [ ! -x "$f" ]; then
        t_fail "bin/$w missing or not executable"
        continue
    fi
    out="$("$f" --help </dev/null 2>&1)"
    rc=$?
    if [ "$rc" -eq 0 ] && grep -qi "usage" <<<"$out"; then
        t_pass "$w --help prints usage and exits 0"
    else
        t_fail "$w --help: rc=$rc (expected 0 with usage text)"
    fi
    out="$("$f" -h </dev/null 2>&1)"
    rc=$?
    if [ "$rc" -eq 0 ] && grep -qi "usage" <<<"$out"; then
        t_pass "$w -h prints usage and exits 0"
    else
        t_fail "$w -h: rc=$rc (expected 0 with usage text)"
    fi
done

# -------- RF confirmation gate ----------------------------------------------
section "RF confirmation gate (confirm_transmit)"

# Non-interactive without a bypass must refuse (fail closed).
if confirm_transmit 0 </dev/null >/dev/null 2>&1; then
    t_fail "gate open non-interactively without a bypass"
else
    t_pass "gate refuses non-interactively without a bypass"
fi
# -y/--yes bypass.
if confirm_transmit 1 </dev/null >/dev/null 2>&1; then
    t_pass "gate bypassed with -y/--yes"
else
    t_fail "gate refused despite -y/--yes"
fi
# CMAS_ASSUME_CAGE=1 bypass.
if CMAS_ASSUME_CAGE=1 confirm_transmit 0 </dev/null >/dev/null 2>&1; then
    t_pass "gate bypassed with CMAS_ASSUME_CAGE=1"
else
    t_fail "gate refused despite CMAS_ASSUME_CAGE=1"
fi

# TTY behaviour via script(1): "YES" accepts, anything else refuses.
if have_cmd script; then
    if printf 'YES\n' | script -qec "bash -c 'source \"$CMAS_ROOT/scripts/cmas_common.sh\"; confirm_transmit 0'" /dev/null >/dev/null 2>&1; then
        t_pass "gate accepts typed YES on a TTY"
    else
        t_fail "gate refused typed YES on a TTY"
    fi
    if printf 'no\n' | script -qec "bash -c 'source \"$CMAS_ROOT/scripts/cmas_common.sh\"; confirm_transmit 0'" /dev/null >/dev/null 2>&1; then
        t_fail "gate accepted a non-YES answer on a TTY"
    else
        t_pass "gate refuses a non-YES answer on a TTY"
    fi
else
    t_skip "script(1) not available - TTY gate paths untested"
fi

# Full script level: a non-interactive start with no bypass must die before
# starting anything. Only meaningful as root (require_root precedes the gate);
# the gate itself sits before any srs process is launched, so this is safe.
if [ "$(id -u)" -eq 0 ]; then
    if bash "$CMAS_ROOT/scripts/start_cmas.sh" usrp </dev/null >/dev/null 2>&1; then
        t_fail "start_cmas.sh started non-interactively without confirmation"
    else
        t_pass "start_cmas.sh refuses a non-interactive start without a bypass"
    fi
    if pgrep -x srsenb >/dev/null 2>&1 || pgrep -x srsepc >/dev/null 2>&1; then
        t_fail "start_cmas.sh refusal left srs processes running"
    else
        t_pass "no srs processes leaked by the refused start"
    fi
else
    t_skip "not root - start_cmas.sh refusal path untested"
fi

# -------- verify_cmas.sh exit codes ------------------------------------------
section "verify_cmas.sh exit codes (temp tree)"

if ! have_cmd srsenb || ! have_cmd srsepc; then
    t_skip "srsRAN binaries not on PATH - verify exit-code tests skipped"
else
    TMPD="$(mktemp -d)"
    cp -r "$CMAS_ROOT/scripts" "$CMAS_ROOT/config" "$TMPD/"

    # Healthy tree, cell stopped, no pidfiles: verify must exit 0. (If a cell
    # is currently running on this box the outcome depends on its health, so
    # skip rather than guess.)
    if pgrep -x srsenb >/dev/null 2>&1 || pgrep -x srsepc >/dev/null 2>&1; then
        t_skip "a cell is running - healthy-tree verify check skipped"
    else
        CMAS4G_PID_EPC="$TMPD/no_epc.pid" CMAS4G_PID_ENB="$TMPD/no_enb.pid" \
        CMAS4G_PID_HACKRF="$TMPD/no_hackrf.pid" \
            bash "$TMPD/scripts/verify_cmas.sh" </dev/null >"$TMPD/verify_ok.out" 2>&1
        rc=$?
        if [ "$rc" -eq 0 ]; then
            t_pass "verify exits 0 on a healthy (stopped) tree"
        else
            t_fail "verify exited $rc on a healthy tree (expected 0)"
        fi
        # gain shown with its 0-89.8 dB scale context
        if grep -q "0-89.8" "$TMPD/verify_ok.out"; then
            t_pass "verify shows TX gain with the 0-89.8 dB scale context"
        else
            t_fail "verify gain line lacks the 0-89.8 dB scale context"
        fi
    fi

    # Missing config file -> exit 1.
    mv "$TMPD/config/sib.conf" "$TMPD/config/sib.conf.bak"
    if bash "$TMPD/scripts/verify_cmas.sh" </dev/null >/dev/null 2>&1; then
        t_fail "verify exits 0 with sib.conf missing (expected non-zero)"
    else
        t_pass "verify exits non-zero when a config file is missing"
    fi
    mv "$TMPD/config/sib.conf.bak" "$TMPD/config/sib.conf"

    # SIB12 not scheduled -> exit 1.
    sed -i -E '/si_mapping_info/ s/\[[^]]*\b12\b[^]]*\]/[ ]/' "$TMPD/config/sib.conf"
    if bash "$TMPD/scripts/verify_cmas.sh" </dev/null >/dev/null 2>&1; then
        t_fail "verify exits 0 with SIB12 unscheduled (expected non-zero)"
    else
        t_pass "verify exits non-zero when SIB12 is not scheduled"
    fi

    # Stale pidfile while nothing runs -> exit 1 (process expected but down).
    echo 999999 > "$TMPD/dead_enb.pid"
    if CMAS4G_PID_EPC="$TMPD/no_epc.pid" CMAS4G_PID_ENB="$TMPD/dead_enb.pid" \
       CMAS4G_PID_HACKRF="$TMPD/no_hackrf.pid" \
       bash "$TMPD/scripts/verify_cmas.sh" </dev/null >/dev/null 2>&1; then
        t_fail "verify exits 0 with a stale pidfile (expected non-zero)"
    else
        t_pass "verify exits non-zero on a stale pidfile (expected process down)"
    fi

    rm -rf "$TMPD"
fi

# -------- clock-source rewrite ------------------------------------------------
section "Clock source (set_clock/get_clock on a temp config)"

TMPD="$(mktemp -d)"
cp "$CFG_DIR/enb_usrp.conf" "$TMPD/enb_usrp.conf"

# Run the mutations in one subshell, print results, assert in this shell so
# the pass/fail counters stay correct.
clock_results="$(
    ENB_USRP_CONF_OVERRIDE="$TMPD/enb_usrp.conf"
    (
        ENB_USRP_CONF="$ENB_USRP_CONF_OVERRIDE"
        echo "default=$(get_clock)"
        set_clock external
        echo "external=$(get_clock)"
        echo "args_external=$(_cfg_value "$ENB_USRP_CONF" device_args)"
        set_clock gpsdo
        echo "gpsdo=$(get_clock)"
        echo "args_gpsdo=$(_cfg_value "$ENB_USRP_CONF" device_args)"
        set_clock internal
        echo "internal=$(get_clock)"
        echo "args_internal=$(_cfg_value "$ENB_USRP_CONF" device_args)"
        # other device_args tokens must survive
        sed -i -E "s|^[[:space:]]*device_args[[:space:]]*=.*|device_args = type=b200,serial=123,num_recv_frames=64|" "$ENB_USRP_CONF"
        set_clock external
        echo "args_preserve=$(_cfg_value "$ENB_USRP_CONF" device_args)"
        set_clock bogus 2>/dev/null
        echo "bogus_rc=$?"
    )
)"
get_clk() { sed -n "s/^$2=//p" <<<"$1" | head -n1; }
c_default="$(get_clk "$clock_results" default)"
c_external="$(get_clk "$clock_results" external)"
c_args_ext="$(get_clk "$clock_results" args_external)"
c_gpsdo="$(get_clk "$clock_results" gpsdo)"
c_args_gps="$(get_clk "$clock_results" args_gpsdo)"
c_internal="$(get_clk "$clock_results" internal)"
c_args_int="$(get_clk "$clock_results" args_internal)"
c_args_prev="$(get_clk "$clock_results" args_preserve)"
c_bogus="$(get_clk "$clock_results" bogus_rc)"

[ "$c_default" = "internal" ] \
    && t_pass "get_clock defaults to internal" \
    || t_fail "get_clock default = '$c_default' (expected internal)"
[ "$c_external" = "external" ] && [ "$c_args_ext" = "type=b200,clock_source=external" ] \
    && t_pass "set_clock external -> clock_source=external" \
    || t_fail "set_clock external: clock='$c_external' args='$c_args_ext'"
[ "$c_gpsdo" = "gpsdo" ] && [ "$c_args_gps" = "type=b200,clock_source=gpsdo" ] \
    && t_pass "set_clock gpsdo replaces (no duplicate clock_source)" \
    || t_fail "set_clock gpsdo: clock='$c_gpsdo' args='$c_args_gps'"
[ "$c_internal" = "internal" ] && [ "$c_args_int" = "type=b200" ] \
    && t_pass "set_clock internal strips clock_source" \
    || t_fail "set_clock internal: clock='$c_internal' args='$c_args_int'"
[ "$c_args_prev" = "type=b200,serial=123,num_recv_frames=64,clock_source=external" ] \
    && t_pass "set_clock preserves other device_args tokens" \
    || t_fail "set_clock token preservation: args='$c_args_prev'"
[ "$c_bogus" != "0" ] && [ -n "$c_bogus" ] \
    && t_pass "set_clock rejects an unknown clock source" \
    || t_fail "set_clock accepted 'bogus' (rc=$c_bogus)"

# the shipped config carries the commented clock hint line
if grep -qE '^# clock_source=external' "$CFG_DIR/enb_usrp.conf"; then
    t_pass "enb_usrp.conf ships the commented '# clock_source=external' hint"
else
    t_fail "clock hint line missing in enb_usrp.conf"
fi

rm -rf "$TMPD"

# -------- generate HackRF .bin defaults --------------------------------------
section "Generate HackRF .bin defaults (cmas4g-menu.sh / generate_hackrf_bin.sh)"

MENU="$CMAS_ROOT/scripts/cmas4g-menu.sh"
GEN="$CMAS_ROOT/scripts/generate_hackrf_bin.sh"

if grep -q 'generate_hackrf_bin_menu' "$MENU" && \
   awk '/^generate_hackrf_bin_menu\(\)/,/^}/' "$MENU" | grep -q 'generate_hackrf_bin.sh'; then
    t_pass "cmas4g-menu.sh wires the generate .bin menu to generate_hackrf_bin.sh"
else
    t_fail "cmas4g-menu.sh generate .bin menu does not call generate_hackrf_bin.sh"
fi
if grep -q 'hackrf-tx-files' "$GEN"; then
    t_pass "generate_hackrf_bin.sh writes .bin files to hackrf-tx-files/"
else
    t_fail "generate_hackrf_bin.sh does not target hackrf-tx-files/"
fi
if grep -q 'DEFAULT_SECONDS=30' "$GEN"; then
    t_pass "generate_hackrf_bin.sh defaults to a 30-second capture"
else
    t_fail "generate_hackrf_bin.sh default duration is not 30 seconds"
fi
if grep -q 'Desktop/capture_' "$MENU" "$GEN"; then
    t_fail "old ~/Desktop capture default still present"
else
    t_pass "no ~/Desktop capture default remains"
fi
# Every early-return failure path in generate_hackrf_bin.sh must stop services.
stops="$(grep -c '"$STOP_CMAS"' "$GEN")"
if [ "$stops" -ge 5 ]; then
    t_pass "generate_hackrf_bin.sh stops services on every exit path ($stops stop calls)"
else
    t_fail "generate_hackrf_bin.sh has only $stops stop calls (expected >= 5)"
fi

# -------- alert-message validation (0.2.1) ------------------------------------
section "Alert-message validation (validate_alert_msg / update_alert.sh)"

ok_msg="CMAS TEST MESSAGE - DRAGONOS"
long_msg="$(printf 'A%.0s' $(seq 1 100))"

if validate_alert_msg "$ok_msg" >/dev/null 2>&1; then
    t_pass "validator accepts the default message"
else
    t_fail "validator rejected the default message"
fi
if validate_alert_msg "$long_msg" >/dev/null 2>&1; then
    t_fail "validator accepted a 100-char message (>93)"
else
    t_pass "validator rejects >93 chars (100-char message)"
fi
out="$(validate_alert_msg "éüö €" 2>&1)"
rc=$?
if [ "$rc" -ne 0 ] && grep -q "outside the GSM-7" <<<"$out" && grep -q "é" <<<"$out"; then
    t_pass "validator rejects non-GSM-7 (éüö €) naming the offending char"
else
    t_fail "validator accepted or misreported a non-GSM-7 message (rc=$rc)"
fi
if validate_alert_msg "bad [ bracket" >/dev/null 2>&1; then
    t_fail "validator accepted an extension-set char '['"
else
    t_pass "validator rejects GSM-7 extension-set chars ([ ] { } \\ ~ ^ | \`)"
fi

# A message the validator accepts must also pass test_config.sh's GSM-7 rule
# (and vice versa) - the two must never disagree.
agree=1
for m in "$ok_msg" "$long_msg" "éüö €" "bad [ bracket" "100% coverage (now)!" "Price: 5 dollars"; do
    if validate_alert_msg "$m" >/dev/null 2>&1; then v_rc=0; else v_rc=1; fi
    if [ "${#m}" -le "$MSG_MAX_LEN" ] \
       && ! LC_ALL=C grep -q '[^ -~]' <<<"$m" \
       && ! grep -qF -e '[' -e ']' -e '{' -e '}' -e '\' -e '~' -e '^' -e '|' -e '`' <<<"$m"; then
        t_rc=0
    else
        t_rc=1
    fi
    [ "$v_rc" -eq "$t_rc" ] || { agree=0; t_info "disagreement on '$m': validator=$v_rc test_config rule=$t_rc"; }
done
if [ "$agree" -eq 1 ]; then
    t_pass "validator agrees with test_config.sh's GSM-7 rule on all probes"
else
    t_fail "validator disagrees with test_config.sh's GSM-7 rule"
fi

# Script level: update_alert.sh must hard-reject on a temp tree.
TMPD="$(mktemp -d)"
mkdir -p "$TMPD/proj"
cp -r "$CMAS_ROOT/scripts" "$CMAS_ROOT/config" "$TMPD/proj/"
orig_msg="$(cfg_value "$TMPD/proj/config/sib.conf" warning_message)"

if bash "$TMPD/proj/scripts/update_alert.sh" "$long_msg" >/dev/null 2>&1; then
    t_fail "update_alert.sh accepted a 100-char message"
else
    t_pass "update_alert.sh rejects >93 chars (exit non-zero)"
fi
[ "$(cfg_value "$TMPD/proj/config/sib.conf" warning_message)" = "$orig_msg" ] \
    && t_pass "sib.conf untouched after the >93 rejection" \
    || t_fail "sib.conf written despite the >93 rejection"

if bash "$TMPD/proj/scripts/update_alert.sh" "éüö €" >/dev/null 2>&1; then
    t_fail "update_alert.sh accepted a non-GSM-7 message"
else
    t_pass "update_alert.sh rejects non-GSM-7 chars (exit non-zero)"
fi
[ "$(cfg_value "$TMPD/proj/config/sib.conf" warning_message)" = "$orig_msg" ] \
    && t_pass "sib.conf untouched after the non-GSM-7 rejection" \
    || t_fail "sib.conf written despite the non-GSM-7 rejection"

if bash "$TMPD/proj/scripts/update_alert.sh" "EMERGENCY: this is fine" >/dev/null 2>&1 \
   && [ "$(cfg_value "$TMPD/proj/config/sib.conf" warning_message)" = "EMERGENCY: this is fine" ]; then
    t_pass "update_alert.sh still accepts and writes a valid message"
else
    t_fail "update_alert.sh rejected a valid message"
fi
rm -rf "$TMPD"

# The menu setter must route through the same validator.
if awk '/^change_message\(\)/,/^}/' "$CMAS_ROOT/scripts/cmas4g-menu.sh" | grep -q 'validate_alert_msg'; then
    t_pass "cmas4g-menu.sh change_message uses validate_alert_msg"
else
    t_fail "cmas4g-menu.sh change_message does not validate the message"
fi

# -------- EARFCN range validation (0.2.6) -------------------------------------
section "EARFCN range validation (earfcn_valid / switch_band.sh)"

if earfcn_valid 9410; then t_pass "earfcn_valid accepts 9410 (band 28)"
else t_fail "earfcn_valid rejected 9410"; fi
if earfcn_valid 999999; then t_fail "earfcn_valid accepted 999999"
else t_pass "earfcn_valid rejects 999999 (outside every band range)"; fi
if earfcn_valid abc; then t_fail "earfcn_valid accepted 'abc'"
else t_pass "earfcn_valid rejects non-numeric input"; fi
if earfcn_valid 9210 && earfcn_valid 9659 && ! earfcn_valid 9660; then
    t_pass "earfcn_valid honours band edges (9210/9659 ok, 9660 rejected)"
else
    t_fail "earfcn_valid band-edge behaviour wrong"
fi

TMPD="$(mktemp -d)"
cp "$CFG_DIR"/enb.conf "$CFG_DIR"/enb_usrp.conf "$CFG_DIR"/enb_hackrf.conf "$CFG_DIR"/rr.conf "$TMPD/"
out="$(CMAS_CONF_DIR="$TMPD" bash "$CFG_DIR/switch_band.sh" earfcn 999999 2>&1)"
rc=$?
if [ "$rc" -ne 0 ] && grep -q "outside every known band range" <<<"$out"; then
    t_pass "switch_band.sh rejects EARFCN 999999 and prints the valid ranges"
else
    t_fail "switch_band.sh accepted EARFCN 999999 (rc=$rc)"
fi
if ! grep -qE 'dl_earfcn[[:space:]]*=[[:space:]]*999999' "$TMPD"/enb*.conf "$TMPD"/rr.conf; then
    t_pass "999999 was not written to any config"
else
    t_fail "999999 was written to a config despite rejection"
fi
if CMAS_CONF_DIR="$TMPD" bash "$CFG_DIR/switch_band.sh" earfcn 9410 >/dev/null 2>&1 \
   && grep -qE '^[[:space:]]*dl_earfcn[[:space:]]*=[[:space:]]*9410' "$TMPD/enb_usrp.conf"; then
    t_pass "switch_band.sh still accepts valid EARFCN 9410"
else
    t_fail "switch_band.sh rejected valid EARFCN 9410"
fi
rm -rf "$TMPD"

# The menu custom-EARFCN path must route through earfcn_valid.
if awk '/^change_band\(\)/,/^}/' "$CMAS_ROOT/scripts/cmas4g-menu.sh" | grep -q 'earfcn_valid'; then
    t_pass "cmas4g-menu.sh change_band validates against the canonical table"
else
    t_fail "cmas4g-menu.sh change_band lacks range validation"
fi

# -------- ZMQ-only software mode (0.4.1 / 0.4.2) -------------------------------
section "ZMQ-only software mode (hackrf_tx_state / verify_cmas.sh)"

# Unit level: the decision logic, with device presence forced via the hook.
if is_running hackrf_transfer; then
    t_skip "hackrf_transfer is running - hackrf_tx_state unit checks skipped"
else
    got="$(CMAS4G_HACKRF_PRESENT=0 hackrf_tx_state)"
    [ "$got" = "zmq-only" ] \
        && t_pass "hackrf_tx_state -> zmq-only when no device is attached" \
        || t_fail "hackrf_tx_state with no device = '$got' (expected zmq-only)"
    got="$(CMAS4G_HACKRF_PRESENT=1 hackrf_tx_state)"
    [ "$got" = "missing" ] \
        && t_pass "hackrf_tx_state -> missing when a device is attached but TX is down" \
        || t_fail "hackrf_tx_state with a device attached = '$got' (expected missing)"
fi

# The start script must keep the cell up in the no-device case.
if grep -q "ZMQ-only software mode" "$CMAS_ROOT/scripts/start_cmas.sh"; then
    t_pass "start_cmas.sh hackrf mode has the ZMQ-only degraded path"
else
    t_fail "start_cmas.sh has no ZMQ-only degraded path"
fi

# Script level: verify_cmas.sh against a fake hackrf-profile cell. srsenb and
# srsepc are faked with renamed copies of bash so pgrep sees them; the fake
# eNB's argv carries the enb_hackrf.conf marker that sets hackrf_expected.
if ! have_cmd srsenb || ! have_cmd srsepc; then
    t_skip "srsRAN binaries not on PATH - verify ZMQ-only tests skipped"
elif pgrep -x srsenb >/dev/null 2>&1 || pgrep -x srsepc >/dev/null 2>&1; then
    t_skip "a cell is running - verify ZMQ-only tests skipped"
else
    TMPD="$(mktemp -d)"
    mkdir -p "$TMPD/bin" "$TMPD/cell"
    cp "$(command -v bash)" "$TMPD/bin/srsenb"
    cp "$(command -v bash)" "$TMPD/bin/srsepc"
    printf 'sleep 300\nsleep 300\n' > "$TMPD/cell/enb_hackrf.conf.run"
    printf 'sleep 300\nsleep 300\n' > "$TMPD/cell/epc.run"
    # Detached stdio: an orphaned child sleep of a fake must never inherit
    # this suite's stdout (it would hold a caller's pipe open).
    "$TMPD/bin/srsenb" "$TMPD/cell/enb_hackrf.conf.run" >/dev/null 2>&1 & fake_enb=$!
    "$TMPD/bin/srsepc" "$TMPD/cell/epc.run" >/dev/null 2>&1 & fake_epc=$!
    sleep 1

    if ! is_running srsenb || ! is_running srsepc; then
        t_skip "could not fake a hackrf-profile cell (process spawn failed)"
    else
        out="$(CMAS4G_HACKRF_PRESENT=0 \
              CMAS4G_PID_EPC="$TMPD/no_epc.pid" CMAS4G_PID_ENB="$TMPD/no_enb.pid" \
              CMAS4G_PID_HACKRF="$TMPD/no_hackrf.pid" \
              bash "$CMAS_ROOT/scripts/verify_cmas.sh" </dev/null 2>&1)"
        rc=$?
        if [ "$rc" -eq 0 ] && grep -q "ZMQ-only software mode (no HackRF attached)" <<<"$out"; then
            t_pass "verify passes a device-less ZMQ cell and reports ZMQ-only mode"
        else
            t_fail "verify failed a device-less ZMQ cell (rc=$rc)"
        fi

        out="$(CMAS4G_HACKRF_PRESENT=1 \
              CMAS4G_PID_EPC="$TMPD/no_epc.pid" CMAS4G_PID_ENB="$TMPD/no_enb.pid" \
              CMAS4G_PID_HACKRF="$TMPD/no_hackrf.pid" \
              bash "$CMAS_ROOT/scripts/verify_cmas.sh" </dev/null 2>&1)"
        rc=$?
        if [ "$rc" -ne 0 ] && grep -q "hackrf_transfer not running" <<<"$out"; then
            t_pass "verify still fails when a HackRF IS attached but TX is down"
        else
            t_fail "verify passed with a device attached but hackrf_transfer down (rc=$rc)"
        fi
    fi

    # Tear down the fakes aggressively: the scripts are just `sleep 300` loops,
    # and a SIGTERM may leave a child sleep behind as an orphan.
    kill -9 "$fake_enb" "$fake_epc" 2>/dev/null || true
    pkill -9 -P "$fake_enb" 2>/dev/null || true
    pkill -9 -P "$fake_epc" 2>/dev/null || true
    # Belt-and-suspenders: any fake srsenb/srsepc whose argv contains our temp
    # tree must not survive this suite.
    pkill -9 -f "$TMPD/bin/srsenb" 2>/dev/null || true
    pkill -9 -f "$TMPD/bin/srsepc" 2>/dev/null || true
    wait "$fake_enb" "$fake_epc" 2>/dev/null || true
    rm -rf "$TMPD"
fi

maybe_standalone_summary
