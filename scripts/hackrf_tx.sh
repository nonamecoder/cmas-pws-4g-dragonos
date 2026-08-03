#!/bin/bash
#
# hackrf_tx.sh - convenience wrapper for the HackRF transmit stage
#
# The real transmit stage is hackrf/hackrf_tx.sh (ZMQ bridge -> hackrf_transfer);
# this wrapper simply forwards to it so the script is reachable from scripts/
# as well. Run with --help to see the available options.
#
# Note: start_cmas.sh hackrf already runs this stage automatically.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

exec "$PROJECT_ROOT/hackrf/hackrf_tx.sh" "$@"
