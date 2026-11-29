#!/usr/bin/env bats
# bats file_tags=core
#
# Copyright (c) 2026 Pointmatic, (https://www.pointmatic.com)
# SPDX-License-Identifier: Apache-2.0
#
# The CI/CD guide is the page a reader reaches for when wiring pyve into a
# runner, and two of its claims are the ones that actually break builds:
# which pyve install form works, and that the venv backend needs a version
# manager rather than any `python` on PATH. Both drifted from the code once
# already, so they are pinned here.
#
# These are text assertions on a text artifact — the doc IS the deliverable.
# The behavioral contracts the prose describes are locked separately in
# test_ci_version_manager_contract.bats.

CI_DOC="${BATS_TEST_DIRNAME}/../../docs/site/ci-cd.md"

@test "ci-cd.md exists" {
    [ -f "$CI_DOC" ]
}

@test "ci-cd.md never tells a reader to install pyve with the retired '--install' flag" {
    # pyve.sh catches `--install` with legacy_flag_error and exits non-zero,
    # so an example using it fails at its first step.
    run grep -n -- "pyve.sh --install" "$CI_DOC"
    [ "$status" -ne 0 ]
}

@test "ci-cd.md installs pyve with the v3 'self install' form" {
    run grep -q -- "pyve.sh self install" "$CI_DOC"
    [ "$status" -eq 0 ]
}

@test "ci-cd.md states the venv backend's version-manager requirement in prose" {
    # Not just inferable from example YAML — the failure this guards is a
    # reader who substitutes an interpreter for a manager.
    run grep -qi "requires a Python version manager" "$CI_DOC"
    [ "$status" -eq 0 ]
}

@test "ci-cd.md says a bare python on PATH is not enough" {
    run grep -qi "does not fall back to a bare" "$CI_DOC"
    [ "$status" -eq 0 ]
}

@test "ci-cd.md names actions/setup-python as insufficient on its own" {
    # The first thing a GitHub Actions reader reaches for, and it produces a
    # working `python` that pyve still rejects.
    run grep -q "actions/setup-python" "$CI_DOC"
    [ "$status" -eq 0 ]
}

@test "ci-cd.md documents that asdf additionally needs its python plugin" {
    run grep -q "asdf plugin add python" "$CI_DOC"
    [ "$status" -eq 0 ]
}

@test "ci-cd.md includes a pyenv example" {
    # pyve supports pyenv and detects it with a bare `command -v pyenv` (no
    # plugin step), which makes it the cheaper runner choice — but the page
    # had no pyenv example at all.
    run grep -q "pyenv" "$CI_DOC"
    [ "$status" -eq 0 ]
}

@test "ci-cd.md tells CI users to pass --python-version explicitly" {
    # init seeds the version from its own default and never reads an existing
    # .tool-versions / .python-version, so a version installed a step earlier
    # is ignored unless the flag carries it in.
    run grep -qi "Pass .--python-version. explicitly in CI" "$CI_DOC"
    [ "$status" -eq 0 ]
}

@test "ci-cd.md's venv workflow steps pin the version they installed" {
    # A copyable workflow step — `run: pyve init …` (Actions), `- pyve init …`
    # (GitLab), `RUN pyve init …` (Docker) — on the venv backend must carry
    # --python-version, or it silently pins pyve's default instead of the
    # version the example installed a step earlier. Bare prose/bash snippets
    # illustrating one other flag are not workflow steps and are exempt.
    run grep -nE "^[[:space:]]*(run:|-|RUN)[[:space:]]+pyve init( --no-direnv| --backend venv)" "$CI_DOC"
    [ "$status" -ne 0 ]
}

@test "ci-cd.md shows registering an interpreter under PYENV_ROOT/versions" {
    # The register-don't-compile pattern: satisfies is_python_version_installed
    # without a from-source CPython build.
    run grep -q "PYENV_ROOT" "$CI_DOC"
    [ "$status" -eq 0 ]
}
