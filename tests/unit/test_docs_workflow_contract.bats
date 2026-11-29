#!/usr/bin/env bats
# bats file_tags=core
#
# Copyright (c) 2026 Pointmatic, (https://www.pointmatic.com)
# SPDX-License-Identifier: Apache-2.0
#
# The docs deploy job runs `mkdocs build --strict` with the
# git-revision-date-localized plugin enabled. On GitHub Actions that plugin
# logs a WARNING whenever it sees a one-commit (shallow) history, and --strict
# turns any warning into a failed build. actions/checkout defaults to
# fetch-depth 1, so the pairing "plugin on + strict on + default checkout"
# cannot build. The checkout depth is the only one of the three that is not
# visible in mkdocs.yml, so it is pinned here.
#
# Text assertions on a config artifact: the failure only reproduces on a
# shallow clone under GITHUB_ACTIONS, which a local unit run never is.

WORKFLOW="${BATS_TEST_DIRNAME}/../../.github/workflows/deploy-docs.yml"
MKDOCS_YML="${BATS_TEST_DIRNAME}/../../mkdocs.yml"

# Print the body of the actions/checkout step (up to the next step).
_checkout_step() {
    awk '
        /^[[:space:]]*- / { in_step = 0 }
        /uses:[[:space:]]*actions\/checkout@/ { in_step = 1 }
        in_step { print }
    ' "$WORKFLOW"
}

@test "deploy-docs workflow exists" {
    [ -f "$WORKFLOW" ]
}

@test "deploy-docs: full-history checkout while the git-revision-date plugin builds under --strict" {
    # Only binding while all three conditions hold; drop the plugin or
    # --strict and a shallow checkout is fine again.
    grep -q "git-revision-date-localized" "$MKDOCS_YML" || skip "plugin not enabled"
    grep -q -- "mkdocs build --strict" "$WORKFLOW" || skip "build is not strict"

    run _checkout_step
    [ "$status" -eq 0 ]
    [[ "$output" =~ fetch-depth:[[:space:]]*0 ]]
}
