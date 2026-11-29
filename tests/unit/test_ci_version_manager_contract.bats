#!/usr/bin/env bats
# bats file_tags=core
#
# Copyright (c) 2026 Pointmatic, (https://www.pointmatic.com)
# SPDX-License-Identifier: Apache-2.0
#
# The two behavioral contracts the CI/CD guide's version-manager section
# promises. The guide is prose; these are its teeth.
#
#   1. A bare `python` on PATH is not a version manager. This is the trap
#      that costs CI authors the most time: `actions/setup-python` yields a
#      working interpreter, and pyve still refuses, because pyve queries a
#      *manager* — never PATH.
#   2. pyenv treats any directory under $PYENV_ROOT/versions/ as installed.
#      That is what makes "register an existing interpreter" a legitimate
#      alternative to a multi-minute from-source build in CI. Asserted
#      against real pyenv where present rather than against a stub, since
#      the claim is about pyenv's behavior, not about pyve's.

load ../helpers/test_helper.bash

setup() {
    setup_pyve_env
    create_test_dir

    export ORIGINAL_HOME="$HOME"
    export ORIGINAL_PATH="$PATH"
    export HOME="$TEST_DIR/home"
    mkdir -p "$HOME"

    export SHIM_DIR="$TEST_DIR/bin"
    mkdir -p "$SHIM_DIR"
    # Resolve the host's real pyenv BEFORE scrubbing PATH — the registration
    # tests below drive it deliberately, and would otherwise skip themselves
    # against the very scrub that hides it.
    REAL_PYENV="$(command -v pyenv 2>/dev/null || true)"
    export REAL_PYENV
    # Scrubbed PATH: no real asdf/pyenv leaks in. Tests opt into what they need.
    export PATH="$SHIM_DIR:/usr/bin:/bin"

    VERSION_MANAGER=""
}

teardown() {
    export HOME="$ORIGINAL_HOME"
    export PATH="$ORIGINAL_PATH"
    unset PYENV_ROOT
    cleanup_test_dir
}

# A working `python` on PATH — exactly what actions/setup-python provides.
make_python_shim() {
    cat > "$SHIM_DIR/python" << 'EOF'
#!/usr/bin/env bash
[[ "$1" == "--version" ]] && { echo "Python 3.11.7"; exit 0; }
exit 0
EOF
    chmod +x "$SHIM_DIR/python"
    cp "$SHIM_DIR/python" "$SHIM_DIR/python3"
}

# ────────────────────────────────────────────────────────────────────
# Contract 1 — an interpreter on PATH is not a version manager
# ────────────────────────────────────────────────────────────────────

@test "detect_version_manager: a working python on PATH does not satisfy the requirement" {
    make_python_shim
    # Sanity: the interpreter really is there and really runs.
    run python --version
    assert_status_equals 0
    assert_output_contains "3.11.7"

    run detect_version_manager
    assert_status_equals 1
    assert_output_contains "No Python version manager found"
}

@test "detect_version_manager: the failure names both supported managers" {
    make_python_shim

    run detect_version_manager
    assert_output_contains "asdf"
    assert_output_contains "pyenv"
}

# ────────────────────────────────────────────────────────────────────
# Contract 2 — pyenv registration by directory, no build required
# ────────────────────────────────────────────────────────────────────

@test "is_python_version_installed: pyenv counts a directory under versions/ as installed" {
    [[ -n "$REAL_PYENV" ]] || skip "real pyenv not available on this machine"

    export PYENV_ROOT="$TEST_DIR/pyenv-root"
    mkdir -p "$PYENV_ROOT/versions/3.11.7/bin"
    # Real pyenv on PATH, resolving against our scratch root.
    ln -sf "$REAL_PYENV" "$SHIM_DIR/pyenv"

    VERSION_MANAGER="pyenv"
    run is_python_version_installed "3.11.7"
    assert_status_equals 0
}

@test "is_python_version_installed: a symlinked interpreter registers the same as a built one" {
    [[ -n "$REAL_PYENV" ]] || skip "real pyenv not available on this machine"

    export PYENV_ROOT="$TEST_DIR/pyenv-root"
    mkdir -p "$PYENV_ROOT/versions"
    # Stand in for a runner's prebuilt interpreter (e.g. the toolcache
    # directory actions/setup-python unpacks).
    local prebuilt="$TEST_DIR/toolcache/python/3.11.7"
    mkdir -p "$prebuilt/bin"
    ln -s "$prebuilt" "$PYENV_ROOT/versions/3.11.7"
    ln -sf "$REAL_PYENV" "$SHIM_DIR/pyenv"

    VERSION_MANAGER="pyenv"
    run is_python_version_installed "3.11.7"
    assert_status_equals 0
}

@test "is_python_version_installed: an unregistered version is still absent" {
    [[ -n "$REAL_PYENV" ]] || skip "real pyenv not available on this machine"

    export PYENV_ROOT="$TEST_DIR/pyenv-root"
    mkdir -p "$PYENV_ROOT/versions/3.11.7"
    ln -sf "$REAL_PYENV" "$SHIM_DIR/pyenv"

    VERSION_MANAGER="pyenv"
    run is_python_version_installed "3.12.0"
    assert_status_equals 1
}
