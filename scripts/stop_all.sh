#!/bin/bash
#
# stop_all.sh - stop all CMAS/ETWS services
#
# Thin wrapper around scripts/stop_cmas.sh.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

exec "$PROJECT_ROOT/scripts/stop_cmas.sh" "$@"
