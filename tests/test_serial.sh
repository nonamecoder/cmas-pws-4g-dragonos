#!/bin/bash
# tests/test_serial.sh - verify 4G serial-number auto-increment helpers.
# Uses a temporary copy of sib.conf and a temporary state dir so neither the
# real config nor the live serial state is modified.

set -u
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
source "$CMAS_ROOT/scripts/cmas_common.sh"

# Use temp sib.conf and temp state dir (override paths set by cmas_common.sh).
TMP_SIB=$(mktemp)
TMP_STATE_DIR=$(mktemp -d)
cp "$CFG_DIR/sib.conf" "$TMP_SIB"
SIB_CONF="$TMP_SIB"
CMAS4G_STATE_DIR="$TMP_STATE_DIR"
CMAS4G_SERIAL_STATE="$CMAS4G_STATE_DIR/serial_state"

section "serial-number auto-increment"

# Initial serial in temp config should be parsed.
serial="$(cfg_value "$SIB_CONF" serial_num)"
[ -n "$serial" ] && t_pass "initial serial_num parsed ($serial)" || t_fail "serial_num not found"

# cmas_serial_base maps each message_id to its base serial (bases 0x400 apart
# so the 10-bit update number never collides with the next type's range).
base=$(cmas_serial_base 0x1112)
[ "$base" = "3072" ] && t_pass "base for 0x1112 = 3072 (0x0C00)" || t_fail "unexpected base $base"
base=$(cmas_serial_base 0x1113)
[ "$base" = "4096" ] && t_pass "base for 0x1113 = 4096 (0x1000)" || t_fail "unexpected base $base"
base=$(cmas_serial_base 0x1115)
[ "$base" = "6144" ] && t_pass "base for 0x1115 = 6144 (0x1800)" || t_fail "unexpected base $base"
base=$(cmas_serial_base 0x1118)
[ "$base" = "9216" ] && t_pass "base for 0x1118 = 9216 (0x2400)" || t_fail "unexpected base $base"
if cmas_serial_base 0x9999 >/dev/null 2>&1; then
    t_fail "cmas_serial_base accepted unknown message id 0x9999"
else
    t_pass "cmas_serial_base rejects unknown message id"
fi

# First next should be base + 1
next=$(serial_next 0x1112)
expected=$((3072 + 1))
[ "$next" = "$expected" ] && t_pass "serial_next 0x1112 -> $next" || t_fail "serial_next returned $next (expected $expected)"

# Second next should be base + 2
next=$(serial_next 0x1112)
expected=$((3072 + 2))
[ "$next" = "$expected" ] && t_pass "serial_next again -> $next" || t_fail "serial_next returned $next (expected $expected)"

# Legacy state values (0-15 from the old 4-bit counter) stay valid: a stored
# 15 increments to 16 under the 10-bit scheme, no migration needed.
echo "0x1112=15" > "$CMAS4G_SERIAL_STATE"
next=$(serial_next 0x1112)
expected=$((3072 + 16))
[ "$next" = "$expected" ] && t_pass "legacy state 15 -> update number 16 (serial $next)" \
    || t_fail "legacy state returned $next (expected $expected)"

# The 10-bit update number wraps 0x3FF -> 0x0 (state seeded at 1023 => serial = base+0)
echo "0x1112=1023" > "$CMAS4G_SERIAL_STATE"
next=$(serial_next 0x1112)
[ "$next" = "3072" ] && t_pass "update number wraps 1023 -> 0 (serial $next)" \
    || t_fail "wrap returned $next (expected 3072)"
[ "$(serial_current 0x1112)" = "0" ] && t_pass "serial_current reads back 0 after wrap" \
    || t_fail "serial_current = $(serial_current 0x1112) (expected 0)"

# Counters are independent per message_id (0x1112 wrap did not touch 0x1115)
next=$(serial_next 0x1115)
expected=$((6144 + 1))
[ "$next" = "$expected" ] && t_pass "serial_next 0x1115 independent -> $next" \
    || t_fail "serial_next 0x1115 returned $next (expected $expected)"

# 17 consecutive increments must produce 17 DISTINCT serials (regression test
# for the old 4-bit counter, which wrapped after 16).
serials=$(for i in $(seq 1 17); do serial_next 0x1116; done)
distinct=$(printf '%s\n' "$serials" | sort -u | wc -l)
[ "$distinct" = "17" ] && t_pass "17 consecutive increments are distinct" \
    || t_fail "only $distinct distinct serials across 17 increments"
last=$(printf '%s\n' "$serials" | tail -1)
expected=$((0x1C00 + 17))
[ "$last" = "$expected" ] && t_pass "17th increment = base+17 ($last)" \
    || t_fail "17th increment = $last (expected $expected)"

# set_serial writes the value (hex passes through unchanged)
set_serial 0x0C42
newval="$(cfg_value "$SIB_CONF" serial_num)"
[ "$newval" = "0x0C42" ] && t_pass "set_serial wrote 0x0C42" || t_fail "set_serial wrote $newval (expected 0x0C42)"
set_serial 0x0C9A
newval="$(cfg_value "$SIB_CONF" serial_num)"
[ "$newval" = "0x0C9A" ] && t_pass "set_serial wrote 0x0C9A unchanged" || t_fail "set_serial wrote $newval (expected 0x0C9A)"

# Cleanup
rm -f "$TMP_SIB"
rm -rf "$TMP_STATE_DIR"

maybe_standalone_summary
