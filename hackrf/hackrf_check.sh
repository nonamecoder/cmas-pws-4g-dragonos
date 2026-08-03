#!/bin/bash
#
# hackrf_check.sh - preflight / diagnostics for the HackRF ZMQ transmit path.
#
# Verifies everything zmq_to_hackrf_pipe.py + hackrf_tx.sh need:
#   - hackrf_transfer / hackrf_info present
#   - HackRF One detected on USB
#   - python3 + pyzmq + numpy importable
#   - srsenb present (system srsRAN 4G, not rebuilt here)
#   - srsENB ZMQ tx_port (2000) listening, if a session is running
#
# Exit status: 0 = all required checks passed, 1 = a required check failed.
# (Optional checks - python_hackrf, a live ZMQ port - only warn.)
#
set -uo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'

ZMQ_TX_PORT_NUM="${ZMQ_TX_PORT_NUM:-2000}"
fail=0

pass()  { echo -e "  ${GREEN}[ OK ]${NC} $1"; }
warn()  { echo -e "  ${YELLOW}[WARN]${NC} $1"; }
err()   { echo -e "  ${RED}[FAIL]${NC} $1"; fail=1; }

echo -e "${CYAN}=== HackRF ZMQ path diagnostics ===${NC}"

# --- required tools --------------------------------------------------------
if command -v hackrf_transfer >/dev/null 2>&1; then
    pass "hackrf_transfer: $(command -v hackrf_transfer)"
else
    err "hackrf_transfer not found (install hackrf tools)"
fi

if command -v hackrf_info >/dev/null 2>&1; then
    if hackrf_info >/dev/null 2>&1; then
        serial="$(hackrf_info 2>/dev/null | grep -i 'Serial number' | head -1 | awk -F: '{print $2}' | xargs)"
        pass "HackRF detected${serial:+ (serial ${serial})}"
    else
        err "HackRF NOT detected - check USB / permissions (plugdev) / run as root"
    fi
else
    err "hackrf_info not found (install hackrf tools)"
fi

# --- python deps -----------------------------------------------------------
if command -v python3 >/dev/null 2>&1; then
    pass "python3: $(python3 --version 2>&1)"
    if python3 -c 'import zmq' 2>/dev/null; then
        pass "python module: pyzmq $(python3 -c 'import zmq; print(zmq.__version__)' 2>/dev/null)"
    else
        err "python module 'zmq' (pyzmq) missing - pip3 install pyzmq"
    fi
    if python3 -c 'import numpy' 2>/dev/null; then
        pass "python module: numpy $(python3 -c 'import numpy; print(numpy.__version__)' 2>/dev/null)"
    else
        err "python module 'numpy' missing - pip3 install numpy"
    fi
    if python3 -c 'import python_hackrf' 2>/dev/null; then
        pass "python module: python_hackrf (optional all-Python bridge available)"
    else
        warn "python_hackrf not installed (optional; pipe bridge does not need it)"
    fi
else
    err "python3 not found"
fi

# --- system srsRAN (must already exist; this add-on does not build it) -----
if command -v srsenb >/dev/null 2>&1; then
    pass "srsenb: $(command -v srsenb)"
else
    err "srsenb not found - install system srsRAN 4G with ZMQ first"
fi

# --- live ZMQ port (only meaningful while a session runs) ------------------
if ss -tlnH 2>/dev/null | grep ":${ZMQ_TX_PORT_NUM}[[:space:]]" >/dev/null 2>&1; then
    pass "srsENB ZMQ tx_port ${ZMQ_TX_PORT_NUM} is listening (session active)"
else
    warn "srsENB ZMQ tx_port ${ZMQ_TX_PORT_NUM} not listening (start srsENB to transmit)"
fi

echo
if [ "$fail" -eq 0 ]; then
    echo -e "${GREEN}All required HackRF ZMQ checks passed.${NC}"
    exit 0
else
    echo -e "${RED}One or more required checks failed - see [FAIL] lines above.${NC}"
    exit 1
fi
