#!/bin/bash
#
# install.sh - main installer for cmas-pws-4g-dragonos
#
# Installs the add-on command wrappers into /usr/local/bin and runs the test
# suite.  It does NOT rebuild or modify the system srsRAN install.

set -euo pipefail

PROJECT_ROOT="/usr/src/cmas-pws-4g-dragonos"
BIN_SRC="$PROJECT_ROOT/bin"
BIN_DST="/usr/local/bin"

cat <<'BANNER'
================================================================
  cmas-pws-4g-dragonos installer
  CMAS/ETWS add-on over the existing system srsRAN 4G
================================================================
BANNER

# ---------------------------------------------------------------------------
# OS / platform sanity
# ---------------------------------------------------------------------------
if [ "$(uname -s)" != "Linux" ]; then
    echo "WARNING: this installer was written for Linux/DragonOS." >&2
    echo "Continuing anyway, but your mileage may vary." >&2
fi

if [ "$(id -u)" -ne 0 ]; then
    echo "ERROR: installer must run as root. Try: sudo $0" >&2
    exit 1
fi

# ---------------------------------------------------------------------------
# Verify system srsRAN and ZMQ plugin
# ---------------------------------------------------------------------------
if [ ! -x "/usr/local/bin/srsenb" ] || [ ! -x "/usr/local/bin/srsepc" ]; then
    echo "ERROR: /usr/local/bin/srsenb and /usr/local/bin/srsepc not found." >&2
    echo "       Install srsRAN 4G first; this add-on does not build it." >&2
    exit 1
fi

if ! /usr/local/bin/srsenb --version 2>&1 | grep -q 'libsrsran_rf_zmq' && \
   [ ! -f /usr/local/lib/libsrsran_rf_zmq.so ]; then
    echo "WARNING: srsenb --version does not list libsrsran_rf_zmq." >&2
    echo "         The HackRF/ZMQ path requires the ZMQ RF plugin." >&2
fi

# ---------------------------------------------------------------------------
# Ensure project directory exists with correct layout
# ---------------------------------------------------------------------------
mkdir -p "$PROJECT_ROOT"
for d in bin config hackrf scripts docs tests; do
    if [ ! -d "$PROJECT_ROOT/$d" ]; then
        echo "ERROR: required directory missing: $PROJECT_ROOT/$d" >&2
        exit 1
    fi
done

# ---------------------------------------------------------------------------
# Install wrapper scripts
# ---------------------------------------------------------------------------
echo "Installing command wrappers to $BIN_DST ..."
for f in cmas-menu cmas-start cmas-stop cmas-verify cmas-test; do
    src="$BIN_SRC/$f"
    if [ ! -f "$src" ]; then
        echo "ERROR: wrapper missing: $src" >&2
        exit 1
    fi
    install -m 755 "$src" "$BIN_DST/$f"
    echo "  $f"
done

# ---------------------------------------------------------------------------
# Ensure all project scripts are executable
# ---------------------------------------------------------------------------
chmod +x "$PROJECT_ROOT/scripts/"*.sh
chmod +x "$PROJECT_ROOT/bin/"*
chmod +x "$PROJECT_ROOT/tests/"*.sh
[ -f "$PROJECT_ROOT/tests/lib.sh" ] && chmod +x "$PROJECT_ROOT/tests/lib.sh"

# ---------------------------------------------------------------------------
# Run test suite
# ---------------------------------------------------------------------------
echo ""
echo "Running self-test suite ..."
if "$PROJECT_ROOT/tests/run-tests.sh"; then
    echo ""
    echo "Install complete."
    echo ""
    echo "Usage:"
    echo "  sudo cmas-menu      # interactive menu"
    echo "  sudo cmas-start     # start USRP mode (or --hackrf)"
    echo "  sudo cmas-stop      # stop all CMAS services"
    echo "  sudo cmas-verify    # quick status check"
    echo "  sudo cmas-test      # run self-tests"
    exit 0
else
    echo ""
    echo "ERROR: test suite reported failures (see above)." >&2
    exit 1
fi
