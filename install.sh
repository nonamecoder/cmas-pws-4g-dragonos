#!/bin/bash
#
# install.sh - main installer for cmas-pws-4g-dragonos
#
# Installs the add-on command wrappers into /usr/local/bin and runs the
# (static) self-test suite.  It does NOT rebuild or modify the system srsRAN
# install.

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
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
# srsRAN may live in /usr/local/bin (source build) or /usr/bin (DragonOS deb);
# resolve via PATH.
SRSENB_BIN="$(command -v srsenb || true)"
SRSEPC_BIN="$(command -v srsepc || true)"
if [ -z "$SRSENB_BIN" ] || [ -z "$SRSEPC_BIN" ]; then
    echo "ERROR: srsenb and srsepc not found on PATH." >&2
    echo "       Install srsRAN 4G first; this add-on does not build it." >&2
    exit 1
fi
echo "Found system srsRAN: $SRSENB_BIN / $SRSEPC_BIN"

if ! "$SRSENB_BIN" --version 2>&1 | grep 'libsrsran_rf_zmq' >/dev/null 2>&1 && \
   ! ldconfig -p 2>/dev/null | grep 'libsrsran_rf_zmq' >/dev/null 2>&1 && \
   [ ! -f /usr/local/lib/libsrsran_rf_zmq.so ]; then
    echo "WARNING: srsenb --version does not list libsrsran_rf_zmq." >&2
    echo "         The HackRF/ZMQ path requires the ZMQ RF plugin." >&2
fi

# ---------------------------------------------------------------------------
# Ensure project directory exists with correct layout
# ---------------------------------------------------------------------------
for d in bin config hackrf scripts docs tests; do
    if [ ! -d "$PROJECT_ROOT/$d" ]; then
        echo "ERROR: required directory missing: $PROJECT_ROOT/$d" >&2
        exit 1
    fi
done

# ---------------------------------------------------------------------------
# Install wrapper scripts (symlinks so readlink resolves project root)
# ---------------------------------------------------------------------------
mkdir -p "$BIN_DST"
echo "Installing command wrappers to $BIN_DST ..."
for f in cmas4g-menu cmas4g-start cmas4g-stop cmas4g-restart cmas4g-verify cmas4g-test cmas4g-generate-bin cmas4g-transmit-bin; do
    src="$BIN_SRC/$f"
    if [ ! -f "$src" ]; then
        echo "ERROR: wrapper missing: $src" >&2
        exit 1
    fi
    ln -sf "$src" "$BIN_DST/$f"
    echo "  $f"
done

# Clean up the old generic "cmas-*" aliases from previous installs.  All 4G
# commands are now unambiguously prefixed with "cmas4g-" so they cannot be
# confused with the separate 5G "cmas5g-*" stack.
for legacy in cmas-menu cmas-start cmas-stop cmas-restart cmas-verify cmas-test \
              cmas-generate-bin cmas-transmit-bin; do
    rm -f "$BIN_DST/$legacy"
done

# ---------------------------------------------------------------------------
# Ensure all project scripts are executable
# ---------------------------------------------------------------------------
chmod +x "$PROJECT_ROOT/scripts/"*.sh
chmod +x "$PROJECT_ROOT/bin/"*
chmod +x "$PROJECT_ROOT/tests/"*.sh
chmod +x "$PROJECT_ROOT/hackrf/"*.sh "$PROJECT_ROOT/hackrf/"*.py
chmod +x "$PROJECT_ROOT/config/switch_band.sh" 2>/dev/null || true

# ---------------------------------------------------------------------------
# Run test suite (static checks only: install must not depend on whether a
# cell happens to be up right now; runtime checks are available via cmas4g-test)
# ---------------------------------------------------------------------------
echo ""
echo "Running self-test suite (static) ..."
if "$PROJECT_ROOT/tests/run-tests.sh" --static; then
    echo ""
    echo "Install complete."
    echo ""
    echo "Usage:"
    echo "  sudo cmas4g-menu      # interactive menu"
    echo "  sudo cmas4g-start     # start USRP mode (or: sudo cmas4g-start hackrf)"
    echo "  sudo cmas4g-stop      # stop all CMAS services"
    echo "  sudo cmas4g-restart   # restart (optional: usrp|hackrf)"
    echo "  sudo cmas4g-verify    # quick status check"
    echo "  sudo cmas4g-test      # run self-tests"
    echo ""
    echo "All commands use the cmas4g-* prefix so they are not confused with"
    echo "the separate 5G cmas5g-* stack."
    exit 0
else
    echo ""
    echo "ERROR: test suite reported failures (see above)." >&2
    exit 1
fi
