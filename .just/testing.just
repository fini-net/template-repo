# testing.just - Test recipes for template-repo
#
# This module provides testing recipes for the repository

# test PR body update logic
[group('Testing/Automation')]
pr_body_test:
    #!/usr/bin/env bash
    set -euo pipefail

    echo "{{BLUE}}Testing PR body update logic...{{NORMAL}}"

    if .just/lib/pr_body_test.sh; then
        echo "{{GREEN}}All PR body tests passed!{{NORMAL}}"
    else
        echo "{{RED}}Some PR body tests failed{{NORMAL}}"
        exit 1
    fi

# test cue-sync-from-github awk logic (missing/commented keys in [about])
[group('Testing/Automation')]
cue_sync_test:
    #!/usr/bin/env bash
    set -euo pipefail

    echo "{{BLUE}}Testing cue-sync-from-github awk logic...{{NORMAL}}"

    if .just/lib/cue_sync_test.sh; then
        echo "{{GREEN}}All cue-sync tests passed!{{NORMAL}}"
    else
        echo "{{RED}}Some cue-sync tests failed{{NORMAL}}"
        exit 1
    fi

# test repo_urls.sh extraction, mismatch classification, and [urls]
# repointing - including the #420 sync-refusal guard, driven through the
# real cue-sync-from-github recipe in a shimmed workspace
[group('Testing/Automation')]
repo_urls_test:
    #!/usr/bin/env bash
    set -euo pipefail

    echo "{{BLUE}}Testing repo_urls extraction and sync guards...{{NORMAL}}"

    if .just/lib/repo_urls_test.sh; then
        echo "{{GREEN}}All repo_urls tests passed!{{NORMAL}}"
    else
        echo "{{RED}}Some repo_urls tests failed{{NORMAL}}"
        exit 1
    fi

# test the shared Copilot-wait state machine (mocked gh/sleep, fixtures)
[group('Testing/Automation')]
wait_for_copilot_test:
    #!/usr/bin/env bash
    set -euo pipefail

    echo "{{BLUE}}Testing wait_for_copilot state machine...{{NORMAL}}"

    if .just/lib/wait_for_copilot_test.sh; then
        echo "{{GREEN}}All wait_for_copilot tests passed!{{NORMAL}}"
    else
        echo "{{RED}}Some wait_for_copilot tests failed{{NORMAL}}"
        exit 1
    fi

# recipe-mode workspaces drive the real _ensure_cache_ignored recipe
# (#375: .cache/ gitignore protection before recording) and source
# assertions pin the #374 pr/_pr_inner guard split

# test the _ensure_cache_ignored recording guard and the #374 pr guard split
[group('Testing/Automation')]
asciinema_cache_test:
    #!/usr/bin/env bash
    set -euo pipefail

    echo "{{BLUE}}Testing asciinema cache guards...{{NORMAL}}"

    if .just/lib/asciinema_cache_test.sh; then
        echo "{{GREEN}}All asciinema cache tests passed!{{NORMAL}}"
    else
        echo "{{RED}}Some asciinema cache tests failed{{NORMAL}}"
        exit 1
    fi

# recipe-mode workspaces drive the real shellcheck recipe with a failing
# cue shim (#372: stub sandboxing - the real .just/repo-toml.sh path must
# stay untouched) and the real repo_toml_check against stub-marked files

# test the #372 repo-toml stub sandboxing and repo_toml_check sentinel
[group('Testing/Automation')]
repo_toml_stub_test:
    #!/usr/bin/env bash
    set -euo pipefail

    echo "{{BLUE}}Testing repo_toml stub sandboxing...{{NORMAL}}"

    if .just/lib/repo_toml_stub_test.sh; then
        echo "{{GREEN}}All repo_toml stub tests passed!{{NORMAL}}"
    else
        echo "{{RED}}Some repo_toml stub tests failed{{NORMAL}}"
        exit 1
    fi

# test the #373/#380/#499 compliance heuristics: portable grep
# boundaries, the media/executable classification, and the VEX document
# verdict, patterns extracted live from compliance.just so recipe drift
# fails the suite, the verdict driven through the real compliance_check
# recipe
[group('Testing/Automation')]
compliance_test:
    #!/usr/bin/env bash
    set -euo pipefail

    echo "{{BLUE}}Testing compliance heuristics...{{NORMAL}}"

    if .just/lib/compliance_test.sh; then
        echo "{{GREEN}}All compliance heuristic tests passed!{{NORMAL}}"
    else
        echo "{{RED}}Some compliance heuristic tests failed{{NORMAL}}"
        exit 1
    fi

# test the reclean audit: cleaned-file detection, stale import lines,
# the linguist-vendored attribute check (leading-slash lines included,
# #492), the SUPPORT.md sweep (#466), the y/N fix and refusal paths,
# the per-finding `each` mode, and the validate_cleaned_path charter
# (a hostile manifest entry must never be touched) - driven through
# the real reclean recipe in fixture workspaces
[group('Testing/Automation')]
reclean_test:
    #!/usr/bin/env bash
    set -euo pipefail

    echo "{{BLUE}}Testing reclean audit...{{NORMAL}}"

    if .just/lib/reclean_test.sh; then
        echo "{{GREEN}}All reclean tests passed!{{NORMAL}}"
    else
        echo "{{RED}}Some reclean tests failed{{NORMAL}}"
        exit 1
    fi

# test the shellcheck result stamp: skip-on-fresh wiring, fingerprint
# sensitivity, failed-run no-stamp guarantees, pre-commit hook
# behavior, and hooks_install (source assertions + library/recipe/hook
# mode cases)
[group('Testing/Automation')]
shellcheck_stamp_test:
    #!/usr/bin/env bash
    set -euo pipefail

    echo "{{BLUE}}Testing shellcheck stamp caching...{{NORMAL}}"

    if .just/lib/shellcheck_stamp_test.sh; then
        echo "{{GREEN}}All shellcheck stamp tests passed!{{NORMAL}}"
    else
        echo "{{RED}}Some shellcheck stamp tests failed{{NORMAL}}"
        exit 1
    fi

# test the hooks_install provisioning path (#493): a derived repo has
# hooks.just but no .githooks/, so the recipe must download the hook
# from template-repo main - cleanly, leaving nothing behind on failure
# - and must never fetch when the hook exists or when a refusing guard
# fires first. Drives the real recipe in scratch workspaces with curl
# intercepted through a PATH shim (the wait_for_copilot_test precedent)
[group('Testing/Automation')]
hooks_test:
    #!/usr/bin/env bash
    set -euo pipefail

    echo "{{BLUE}}Testing hooks_install provisioning...{{NORMAL}}"

    if .just/lib/hooks_test.sh; then
        echo "{{GREEN}}All hooks provisioning tests passed!{{NORMAL}}"
    else
        echo "{{RED}}Some hooks provisioning tests failed{{NORMAL}}"
        exit 1
    fi

# test the tracked-file byte-stability guard the Checksums
# Verification workflow runs (#498, #513): trailing whitespace (CR
# included), missing or doubled final newline, and the lone-newline
# file end-of-file-fixer would empty, against fixtures written at
# runtime so no committed file carries the bad bytes
[group('Testing/Automation')]
tracked_file_bytes_test:
    #!/usr/bin/env bash
    set -euo pipefail

    echo "{{BLUE}}Testing tracked-file byte stability guard...{{NORMAL}}"

    if .just/lib/tracked_file_bytes_test.sh; then
        echo "{{GREEN}}All tracked-file byte stability tests passed!{{NORMAL}}"
    else
        echo "{{RED}}Some tracked-file byte stability tests failed{{NORMAL}}"
        exit 1
    fi

# test the coverage remap (#514): per-suite kcov reports merged, and
# hits on sandboxed copies (test_update.sh, */.just/lib/<name>)
# credited to the source files, with the --require drift guard
[group('Testing/Automation')]
coverage_remap_test:
    #!/usr/bin/env bash
    set -euo pipefail

    echo "{{BLUE}}Testing coverage remap...{{NORMAL}}"

    if .just/lib/coverage_remap_test.sh; then
        echo "{{GREEN}}All coverage remap tests passed!{{NORMAL}}"
    else
        echo "{{RED}}Some coverage remap tests failed{{NORMAL}}"
        exit 1
    fi

# run every test suite under kcov and merge into one report, scoped to
# the production scripts the just recipes drive (the recipe bodies in
# .just/*.just shell out to these; just itself executes recipe bodies
# from temp files, so kcov traces the .sh implementations the suites
# exercise). Requires kcov (brew install kcov) and bash 4.2+ on PATH
# (macOS ships 3.2 - brew install bash; ubuntu runners ship 5.x)
[group('Testing/Automation')]
coverage:
    #!/usr/bin/env bash
    set -euo pipefail

    if ! command -v kcov &>/dev/null; then
        echo "{{RED}}Error: kcov not found - install it first: brew install kcov{{NORMAL}}"
        exit 1
    fi

    # kcov hardcodes /bin/bash as its trace interpreter, and that bash
    # must be 4.2+ for BASH_XTRACEFD. On macOS /bin/bash is 3.2, where
    # kcov silently degrades to tracing onto real stderr and reports 0%
    # instead of failing - so point kcov at the bash on PATH and fail
    # fast when it is too old (see RELEASE_NOTES v11.6)
    BASH_BIN="$(command -v bash)"
    if ! "$BASH_BIN" -c '(( BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 2) ))'; then
        echo "{{RED}}Error: $BASH_BIN is older than bash 4.2 - kcov tracing needs BASH_XTRACEFD{{NORMAL}}"
        echo "{{YELLOW}}On macOS: brew install bash (the system /bin/bash is stuck on 3.2){{NORMAL}}"
        exit 1
    fi

    # kcov select()s over its pipe descriptors, so an fd at or above
    # FD_SETSIZE (1024) breaks collection - macOS's 1048576 default
    # soft limit lands the pipes up there and kcov aborts with
    # "Failed to exchange stderr for pipe: Bad file descriptor".
    # Clamping to 1024 fixes that and is a no-op on ubuntu runners,
    # whose default is already 1024. -S clamps the soft limit only,
    # leaving the hard cap intact for the suites spawned below.
    if ! ulimit -S -n 1024; then
        echo "{{YELLOW}}Warning: could not clamp the soft fd limit to 1024 - kcov may fail to collect coverage{{NORMAL}}"
    fi

    # absolute on purpose: with a relative output directory kcov drops
    # the hits of a script bash names by a relative path (a sandbox
    # running `bash .just/lib/generate_checksums.sh`), found while
    # fixing #514
    OUTDIR="$PWD/.cache/coverage"
    rm -rf "$OUTDIR"
    mkdir -p "$OUTDIR/raw"

    # glob every suite so new *_test.sh scripts are picked up without
    # editing this recipe; kcov propagates each suite's exit code, so
    # a failing suite fails this recipe through set -e
    shopt -s nullglob
    TESTS=(.just/lib/*_test.sh)
    if [[ ${#TESTS[@]} -eq 0 ]]; then
        echo "{{RED}}Error: no test suites found in .just/lib/{{NORMAL}}"
        exit 1
    fi

    # report scope: production scripts in .just/lib only. The harnesses
    # themselves (_test.sh) are excluded so the numbers reflect the recipe
    # implementations, not self-referential test-runner coverage. The
    # include pattern is wider than the repo's .just/lib on purpose
    # (#514): suites drive their subject through sandboxed copies (any
    # */.just/lib/ in a scratch repo, and run_update_test's
    # test_update.sh), and coverage_remap.sh below credits those hits
    # to the source files. The patterns carry no leading slash: kcov
    # matches them against the path bash reports, which is relative
    # for a sandbox run like `bash .just/lib/generate_checksums.sh`,
    # and the slashed form recorded no copy at all
    for test_script in "${TESTS[@]}"; do
        suite="$(basename "$test_script" .sh)"
        echo "{{BLUE}}Collecting coverage: $suite...{{NORMAL}}"
        kcov --bash-parser="$BASH_BIN" \
            --include-pattern=".just/lib/,test_update.sh" \
            --exclude-pattern="_test.sh" \
            "$OUTDIR/raw/$suite" "$test_script"
    done

    # every entry in raw/ is a complete kcov report: the set -e loop
    # above aborts the recipe the moment any suite run fails, so by
    # the time the merge runs, every suite has produced its report.
    # kcov --merge still builds the HTML view, but the Cobertura upload
    # comes from coverage_remap.sh, which reads the per-suite reports:
    # the kcov merge rebuilds from its binary metadata and drops every
    # sandbox copy, whose temp directory is gone by then (#514)
    echo "{{BLUE}}Merging coverage...{{NORMAL}}"
    kcov --merge "$OUTDIR/merged" "$OUTDIR"/raw/*

    # the merged report directory is named differently across kcov
    # versions (kcov-merged/ in v43, merged-kcov-output/ in v42), so
    # locate it through the cobertura.xml kcov writes there
    MERGED_INDEX="$(find "$OUTDIR/merged" -name cobertura.xml -print -quit)"
    if [[ -z "$MERGED_INDEX" ]]; then
        echo "{{RED}}Error: merged kcov report not found under $OUTDIR/merged{{NORMAL}}"
        exit 1
    fi
    REPORT_DIR="$(dirname "$MERGED_INDEX")"

    # one cobertura.xml per suite run (raw/<suite>/<script>.<hash>/);
    # each suite's kcov-merged/ stub directory holds none. A suite with
    # no report, or more than one, is named rather than counted
    RAW_REPORTS=()
    report_problems=()
    for test_script in "${TESTS[@]}"; do
        suite="$(basename "$test_script" .sh)"
        suite_reports=()
        while IFS= read -r -d '' report; do
            suite_reports+=("$report")
        done < <(find "$OUTDIR/raw/$suite" -path '*/kcov-merged' -prune -o -name cobertura.xml -print0)
        if [[ ${#suite_reports[@]} -eq 1 ]]; then
            RAW_REPORTS+=("${suite_reports[0]}")
        else
            report_problems+=("$suite: ${#suite_reports[@]} cobertura.xml reports under $OUTDIR/raw/$suite, want 1")
        fi
    done
    if [[ ${#report_problems[@]} -gt 0 ]]; then
        echo "{{RED}}Error: kcov did not leave exactly one report per suite:{{NORMAL}}"
        printf '  %s\n' "${report_problems[@]}"
        exit 1
    fi

    # the --require files are the two #514 named: their suites run them
    # only through copies, so zero covered lines means the mapping
    # stopped matching how the harnesses stage those copies
    echo "{{BLUE}}Crediting sandboxed copies to their source files...{{NORMAL}}"
    .just/lib/coverage_remap.sh \
        --require template_update.sh \
        --require generate_checksums.sh \
        "$OUTDIR/cobertura.xml" "${RAW_REPORTS[@]}"

    # overall figure from the remapped report's top-level line-rate
    # (the kcov HTML percentages keep the unmapped view). The anchored
    # <coverage line-rate= form is coverage_remap.sh's own writer,
    # pinned by coverage_remap_test.sh
    RATE="$(sed -n 's/^<coverage line-rate="\([0-9.]*\)".*/\1/p' "$OUTDIR/cobertura.xml")"
    TOTAL="n/a"
    if [[ -n "$RATE" ]]; then
        TOTAL="$(awk -v r="$RATE" 'BEGIN { printf "%.2f", r * 100 }')"
    fi

    echo ""
    echo "{{GREEN}}Coverage collected! Total: ${TOTAL}%{{NORMAL}}"
    echo "  HTML report:  $REPORT_DIR/index.html (kcov view, sandbox copies not credited)"
    echo "  Cobertura:    $OUTDIR/cobertura.xml"
