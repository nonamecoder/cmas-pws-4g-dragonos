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

# Top-level entry point.
if [ -f "$CMAS_ROOT/install.sh" ]; then
    assert_exe "$CMAS_ROOT/install.sh" "install.sh"
else
    t_fail "install.sh missing ($CMAS_ROOT/install.sh)"
fi

# Command wrappers installed by install.sh.
for w in cmas4g-menu cmas4g-start cmas4g-stop cmas4g-restart cmas4g-verify cmas4g-test; do
    assert_exe "$CMAS_ROOT/bin/$w" "bin/$w"
done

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

# Every shipped shell script must at least parse (guards against stale copies
# with syntax errors; catches the class of breakage found in old duplicates).
section "Shell syntax (bash -n)"
_sh_fail=0
for f in "$CMAS_ROOT"/install.sh "$CMAS_ROOT"/bin/* "$CMAS_ROOT"/scripts/*.sh \
         "$CMAS_ROOT"/hackrf/*.sh "$CMAS_ROOT"/config/switch_band.sh \
         "$CMAS_ROOT"/tests/*.sh; do
    [ -f "$f" ] || continue
    if ! bash -n "$f" 2>/dev/null; then
        t_fail "syntax error in ${f#"$CMAS_ROOT"/}"
        _sh_fail=1
    fi
done
[ "$_sh_fail" -eq 0 ] && t_pass "all shell scripts parse (bash -n)"

# The Python bridges must compile too (in-memory compile; py_compile would
# fail on a root-owned __pycache__ even for valid files).
section "Python syntax"
_py_fail=0
for f in "$CMAS_ROOT"/hackrf/*.py; do
    [ -f "$f" ] || continue
    if ! python3 -c 'import sys; compile(open(sys.argv[1]).read(), sys.argv[1], "exec")' "$f" 2>/dev/null; then
        t_fail "python compile error in ${f#"$CMAS_ROOT"/}"
        _py_fail=1
    fi
done
[ "$_py_fail" -eq 0 ] && t_pass "all hackrf/*.py compile"

maybe_standalone_summary
