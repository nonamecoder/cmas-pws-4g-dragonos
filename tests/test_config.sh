#!/bin/bash
# tests/test_config.sh - verify the srsRAN configs carry the DragonOS CMAS
# defaults: PLMN 001-01, test IMSI, USRP EARFCN 650, and a scheduled SIB12
# Presidential-alert message. Run standalone or via tests/run-tests.sh.

set -u
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

ENB_CONFS=("$CFG_DIR/enb_usrp.conf" "$CFG_DIR/enb_hackrf.conf" "$CFG_DIR/enb.conf")
EPC_CONF="$CFG_DIR/epc.conf"
SIB_CONF="$CFG_DIR/sib.conf"
USERDB="$CFG_DIR/user_db.csv"

# -------- PLMN (MCC/MNC) ----------------------------------------------------
section "PLMN 001-01"

check_plmn_in() {  # file label
    local file="$1" label="$2" mcc mnc
    [ -f "$file" ] || { t_warn "$label not present ($file)"; return; }
    mcc="$(cfg_value "$file" mcc)"
    mnc="$(cfg_value "$file" mnc)"
    if [ "$mcc" = "$EXP_MCC" ]; then t_pass "$label mcc = $EXP_MCC"
    else t_fail "$label mcc = '${mcc:-<none>}' (expected $EXP_MCC)"; fi
    if [ "$mnc" = "$EXP_MNC" ]; then t_pass "$label mnc = $EXP_MNC"
    else t_fail "$label mnc = '${mnc:-<none>}' (expected $EXP_MNC)"; fi
}

_enb_seen=0
for c in "${ENB_CONFS[@]}"; do
    [ -f "$c" ] || continue
    _enb_seen=1
    check_plmn_in "$c" "$(basename "$c")"
done
[ "$_enb_seen" -eq 0 ] && t_fail "no eNB config found in $CFG_DIR (enb*.conf)"
check_plmn_in "$EPC_CONF" "epc.conf"

# -------- Test IMSI ---------------------------------------------------------
section "Test IMSI in user_db.csv"
if [ -f "$USERDB" ]; then
    if grep -q "$EXP_IMSI" "$USERDB"; then
        t_pass "IMSI $EXP_IMSI present in user_db.csv"
    else
        t_fail "IMSI $EXP_IMSI not found in user_db.csv"
    fi
    # IMSI must encode the test PLMN prefix 00101
    if grep -qE "(^|,)${EXP_MCC}${EXP_MNC}[0-9]{10}(,|$)" "$USERDB"; then
        t_pass "an IMSI with PLMN prefix 00101 present"
    else
        t_warn "no IMSI with PLMN prefix 00101 present"
    fi
else
    t_fail "user_db.csv missing ($USERDB)"
fi

# -------- USRP carrier (EARFCN 650 -> DL 1935.0 MHz) ---------------------------------------
section "USRP carrier (EARFCN 650 -> DL 1935.0 MHz)"
_earfcn_file="$(first_existing "$CFG_DIR/enb_usrp.conf" "$CFG_DIR/enb.conf")" || true
if [ -n "${_earfcn_file:-}" ]; then
    earfcn="$(cfg_value "$_earfcn_file" dl_earfcn)"
fi
# Stock DragonOS config keeps dl_earfcn in rr.conf; fall back to it.
if [ -z "${earfcn:-}" ] && [ -f "$CFG_DIR/rr.conf" ]; then
    earfcn="$(cfg_value "$CFG_DIR/rr.conf" dl_earfcn)"
    _earfcn_file="$CFG_DIR/rr.conf"
fi
if [ -n "${earfcn:-}" ]; then
    if [ "$earfcn" = "$EXP_EARFCN" ]; then
        t_pass "dl_earfcn = $EXP_EARFCN in $(basename "$_earfcn_file")"
    else
        t_warn "dl_earfcn = $earfcn in $(basename "$_earfcn_file") (default is $EXP_EARFCN)"
    fi
else
    t_fail "dl_earfcn not set in enb_usrp.conf/enb.conf or rr.conf"
fi

# -------- SIB12 / CMAS ------------------------------------------------------
section "SIB12 CMAS configuration (sib.conf)"
if [ ! -f "$SIB_CONF" ]; then
    t_fail "sib.conf missing ($SIB_CONF)"
else
    # 1. sib12 block present
    if grep -qE '^[[:space:]]*sib12[[:space:]]*=' "$SIB_CONF"; then
        t_pass "sib12 block present"
    else
        t_fail "sib12 block missing - no CMAS warning will be broadcast"
    fi

    # 2. SIB12 scheduled in sib1 (si_mapping_info contains 12)
    if grep -E 'si_mapping_info' "$SIB_CONF" | grep -qE '(^|[^0-9])12([^0-9]|$)'; then
        t_pass "SIB12 scheduled (si_mapping_info includes 12)"
    else
        t_fail "SIB12 NOT scheduled - add 12 to si_mapping_info in sib1 (alert won't transmit)"
    fi

    # 3. message_id = 0x1112 (Presidential)
    msgid="$(cfg_value "$SIB_CONF" message_id)"
    msgid_lc="$(printf '%s' "$msgid" | tr 'A-Z' 'a-z')"
    if [ "$msgid_lc" = "$EXP_MSG_ID" ]; then
        t_pass "message_id = $EXP_MSG_ID (Presidential Alert)"
    elif [ -n "$msgid" ]; then
        t_warn "message_id = $msgid (default Presidential is $EXP_MSG_ID; non-0x1112 alerts are user-disableable)"
    else
        t_fail "message_id not set in sib12 block"
    fi

    # 4. data_coding_scheme + serial_num present (informational)
    [ -n "$(cfg_value "$SIB_CONF" data_coding_scheme)" ] \
        && t_pass "data_coding_scheme set" \
        || t_warn "data_coding_scheme not set (0x01 = GSM 7-bit English recommended)"
    [ -n "$(cfg_value "$SIB_CONF" serial_num)" ] \
        && t_pass "serial_num set (bump it to force re-display)" \
        || t_warn "serial_num not set"

    # 5. warning_message: present, <= 93 chars, default match (warn if changed)
    msg="$(cfg_value "$SIB_CONF" warning_message)"
    if [ -z "$msg" ]; then
        t_fail "warning_message not set (field is 'warning_message')"
    else
        len=${#msg}
        if [ "$len" -le "$MSG_MAX_LEN" ]; then
            t_pass "warning_message length OK ($len <= $MSG_MAX_LEN chars)"
        else
            t_fail "warning_message too long ($len > $MSG_MAX_LEN chars - needs multi-segment SIB12)"
        fi
        if [ "$msg" = "$EXP_MSG" ]; then
            t_pass "warning_message matches the documented default"
        else
            t_warn "warning_message is customised: \"$msg\""
        fi
    fi
fi

maybe_standalone_summary
