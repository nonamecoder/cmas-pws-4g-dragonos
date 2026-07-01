#!/bin/bash
# tests/test_layout.sh - verify the project layout and key files are present.
# Run standalone or via tests/run-tests.sh.

set -u
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

section "Project layout ($CMAS_ROOT)"

# Directories every part of the project relies on.
for d in bin config hackrf scripts docs tests; do
    if [ -d "$CMAS_ROOT/$d" ]; then t_pass "directory $d/ exists"
    else t_fail "directory $d/ missing"; fi
done

# Top-level entry points (owned by other components; warn rather than hard-fail
# if a parallel build hasn't produced them yet, but they are expected at install
# time).
if [ -f "$CMAS_ROOT/install.sh" ]; then
    assert_exe "$CMAS_ROOT/install.sh" "install.sh"
else
    t_warn "install.sh not present yet ($CMAS_ROOT/install.sh)"
fi

if [ -e "$CMAS_ROOT/cmas-menu" ]; then
    t_pass "cmas-menu present"
else
    t_warn "cmas-menu not present yet ($CMAS_ROOT/cmas-menu)"
fi

# Documentation (this component).
section "Documentation"
assert_file "$CMAS_ROOT/README.md" "top-level README"
for doc in README QUICKSTART USRP_B210_GUIDE HACKRF_GUIDE CMAS_SIB12 \
           TROUBLESHOOTING SAFETY_AND_LEGAL AI_CONTEXT; do
    assert_file "$CMAS_ROOT/docs/$doc.md" "docs/$doc.md"
done

# HackRF bridge (the docs/tests reference it by name).
section "HackRF path files"
if first_existing "$CMAS_ROOT/hackrf/zmq_to_hackrf_pipe.py" >/dev/null; then
    assert_file "$CMAS_ROOT/hackrf/zmq_to_hackrf_pipe.py" "ZMQ->HackRF bridge"
else
    t_warn "hackrf/zmq_to_hackrf_pipe.py not present yet"
fi
if [ -f "$CMAS_ROOT/hackrf/hackrf_tx.sh" ]; then
    assert_exe "$CMAS_ROOT/hackrf/hackrf_tx.sh" "hackrf_tx.sh"
else
    t_warn "hackrf/hackrf_tx.sh not present yet"
fi

maybe_standalone_summary
