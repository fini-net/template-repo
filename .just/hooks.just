# hooks.just - git hook management
#
# 'just hooks_install' points git's core.hooksPath at the tracked
# .githooks/ directory so the pre-commit shellcheck hook runs on every
# commit that touches the lint inputs (the root justfile or .just/).
# The hook runs 'just shellcheck', which writes
# .cache/shellcheck.stamp on a clean run - that stamp is what lets the
# PR-time _pr-hook shellcheck skip instead of rerunning the full lint
# (see .just/shellcheck.just and .just/lib/shellcheck_stamp.sh).
#
# core.hooksPath (instead of copying into .git/hooks/) keeps the hook
# version-controlled with no copy drift: the tracked file IS the
# running hook, and enable/disable is one git config line.

# install the tracked .githooks/ via core.hooksPath
[group('Process')]
hooks_install:
    #!/usr/bin/env bash
    set -euo pipefail # strict mode

    if [[ ! -x .githooks/pre-commit ]]; then
        echo "{{RED}}Error: .githooks/pre-commit is missing or not executable{{NORMAL}}"
        echo "{{YELLOW}}Re-checkout the repo or run: chmod +x .githooks/pre-commit{{NORMAL}}"
        exit 1
    fi

    git config core.hooksPath .githooks
    echo "{{GREEN}}✓ git hooks installed: core.hooksPath -> .githooks{{NORMAL}}"

    # the hook writes shellcheck stamps into .cache/, so guarantee the
    # directory is gitignored before stamping starts. Reuses the
    # asciinema recording guard: idempotent, and it prints exactly
    # what it changed. Guarded so a derived repo that dropped
    # gh-process.just (which owns the guard recipe) still installs -
    # --show resolves hidden recipes (just --summary omits them).
    if just --show _ensure_cache_ignored >/dev/null 2>&1; then
        just _ensure_cache_ignored
    fi

    echo "{{BLUE}}pre-commit now runs 'just shellcheck' on commits touching justfile or .just/{{NORMAL}}"

# remove the core.hooksPath wiring (the tracked .githooks/ files stay)
[group('Process')]
hooks_uninstall:
    #!/usr/bin/env bash
    set -euo pipefail # strict mode

    # a bare 'git config --get' exits 1 when unset - handled case per
    # the #326/#327 convention
    if ! git config --get core.hooksPath &>/dev/null; then
        echo "{{BLUE}}Nothing to uninstall: core.hooksPath is not set{{NORMAL}}"
        exit 0
    fi
    git config --unset core.hooksPath
    echo "{{GREEN}}✓ git hooks uninstalled (core.hooksPath unset){{NORMAL}}"
