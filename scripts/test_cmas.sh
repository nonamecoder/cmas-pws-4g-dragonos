#!/bin/bash
#
# test_cmas.sh - run the CMAS/ETWS self-test suite
#
# Thin wrapper kept for convenience; the real suite lives in tests/.
# Usage: test_cmas.sh [--static|--runtime|--help]

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(dirname "$SCRIPT_DIR")"

exec "$PROJECT_ROOT/tests/run-tests.sh" "$@"
