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
#
# .githooks/ ships with a template-repo checkout but not with derived
# repos ('just update_from_template' syncs only the .just/ tree), so
# hooks_install also downloads the pre-commit hook from template-repo
# when the file is missing (#493). The download is verified (#511):
# main is resolved to one commit, the hook and .just/CHECKSUMS.json are
# both fetched from that commit, and the hook must match the
# manifest's current "hooks" entry and start with #! before it is made
# executable. That proves the hook is the one template-repo published
# at that commit, not that template-repo itself is trustworthy - the
# same origin trust update_from_template places in every file it
# writes into .just/. When the hook is already present, hooks_install
# leaves it alone but says whether it matches the current template
# version, an older one, or none (locally modified).

# install the tracked .githooks/ via core.hooksPath (downloading and
# verifying the hook from template-repo when a derived repo does not
# carry it, #493 #511)
[group('Process')]
hooks_install:
    #!/usr/bin/env bash
    set -euo pipefail # strict mode

    # a directory at the hook path would make every later step lie
    # (core.hooksPath would point at it, and the hook would silently
    # never run), so name it explicitly instead of letting the
    # provisioning mv crash obscurely
    if [[ -d .githooks/pre-commit ]]; then
        echo "{{RED}}Error: .githooks/pre-commit is a directory, not a hook file{{NORMAL}}"
        exit 1
    fi

    # refuse to silently clobber a different hooks setup (husky,
    # lefthook, a user's own directory). Scope the probe to --local:
    # the unqualified --get reads local->global->system, but the
    # install below writes the local scope, and a repo-local value is
    # the only thing it can clobber. Normalize the comparison first -
    # './.githooks' and an absolute path to this repo's .githooks are
    # the same setup, not a "different" one (#483 review round 2)
    EXISTING_HOOKS_PATH="$(git config --local --get core.hooksPath 2>/dev/null || true)"
    NORM_HOOKS_PATH="${EXISTING_HOOKS_PATH#./}"
    REPO_HOOKS_ABS="$(git rev-parse --show-toplevel)/.githooks"
    if [[ "$NORM_HOOKS_PATH" == "$REPO_HOOKS_ABS" ]]; then
        NORM_HOOKS_PATH=".githooks"
    fi
    if [[ -n "$EXISTING_HOOKS_PATH" && "$NORM_HOOKS_PATH" != ".githooks" ]]; then
        echo "{{RED}}Error: this repo's core.hooksPath is already set to '$EXISTING_HOOKS_PATH'{{NORMAL}}"
        echo "{{YELLOW}}Pointing it at .githooks would disable that setup. To really switch, run:{{NORMAL}}"
        echo "{{YELLOW}}    git config --local --unset core.hooksPath{{NORMAL}}"
        echo "{{YELLOW}}...then run 'just hooks_install' again{{NORMAL}}"
        exit 1
    fi

    # a GLOBAL hooksPath is not clobbered by the local write (local
    # overrides global for this repo only) - but say so, because the
    # surprise is otherwise silent
    GLOBAL_HOOKS_PATH="$(git config --global --get core.hooksPath 2>/dev/null || true)"
    if [[ -n "$GLOBAL_HOOKS_PATH" ]]; then
        echo "{{YELLOW}}Note: core.hooksPath is also set globally to '$GLOBAL_HOOKS_PATH' - this repo-local setting overrides it here; the global value is untouched{{NORMAL}}"
    fi

    # setting core.hooksPath takes git's hook lookup away from
    # .git/hooks entirely - if local hooks live there, say so instead
    # of letting them silently stop running (they are not migrated).
    # git rev-parse --git-path resolves the real hooks directory even
    # in worktrees and submodules, where .git is a file, not a
    # directory (#483 review round 2)
    if [[ -z "$EXISTING_HOOKS_PATH" ]]; then
        HOOKS_DIR="$(git rev-parse --git-path hooks)"
        EXISTING_LOCAL_HOOKS="$(find "$HOOKS_DIR" -maxdepth 1 -type f ! -name '*.sample' 2>/dev/null || true)"
        if [[ -n "$EXISTING_LOCAL_HOOKS" ]]; then
            echo "{{YELLOW}}Warning: core.hooksPath takes over hook lookup from $HOOKS_DIR - these will stop running (not migrated):{{NORMAL}}"
            echo "$EXISTING_LOCAL_HOOKS"
        fi
    fi

    # Provision the hook file. .githooks/ ships with a template-repo
    # checkout, but derived repos receive .just/ only through
    # update_from_template (the sync charter covers no other tree), so
    # a repo that adopted the recipes has hooks.just but no hook to
    # install (#493). Download it from template-repo instead of
    # failing, and verify it before it can run (#511):
    #
    #   1. resolve main to one commit SHA through the GitHub API, so
    #      the hook and the manifest come from the same immutable tree
    #      (raw.githubusercontent.com caches 'main' per file, and a
    #      stale copy of either one would otherwise fail the match)
    #   2. fetch .just/CHECKSUMS.json and the hook from that commit
    #   3. refuse a body that does not start with #! (an HTML or proxy
    #      page that slipped past curl -f) or whose sha256 is not the
    #      manifest's is_latest "hooks" entry
    #
    # This proves integrity against what template-repo published at
    # that commit, the same origin trust update_from_template places
    # in every file it writes into .just/. Every fetch has a timeout
    # and the MAX_RETRIES loop template_update.sh uses, so a hung
    # connection fails instead of blocking the recipe. The temp file
    # lives beside the real hook and only a verified download moves
    # into place, so a refused fetch never leaves a hook behind.
    TEMPLATE_REPO="fini-net/template-repo"
    HOOK_PATH=".githooks/pre-commit"
    MAX_RETRIES=3
    RETRY_DELAY=2
    FETCH_TIMEOUT=20

    # sha256 of a file - the same tool order as compute_checksum in
    # .just/lib/common.sh, inlined so hooks.just stays self-contained
    hook_sha256() {
        if command -v sha256sum &>/dev/null; then
            sha256sum "$1" | awk '{print $1}'
        elif command -v shasum &>/dev/null; then
            shasum -a 256 "$1" | awk '{print $1}'
        else
            return 1
        fi
    }

    have_verify_tools() {
        command -v curl &>/dev/null && command -v jq &>/dev/null \
            && { command -v sha256sum &>/dev/null || command -v shasum &>/dev/null; }
    }

    # fetch_with_retry <url> <out> [extra curl args]: -f fails on HTTP
    # errors, -sS keeps curl's one-line reason on stderr, and the
    # output file is removed after the last failed attempt. Only a
    # failure a retry can fix is retried: no response at all (status
    # 000: DNS, connect, timeout), 429, or a 5xx. A 404 or 403 will not
    # change in two seconds, so it fails at once (#522 review)
    fetch_with_retry() {
        local url="$1" out="$2" attempt=1 status=""
        shift 2
        while true; do
            if status="$(curl -sSL -f --max-time "$FETCH_TIMEOUT" -w '%{http_code}' "$@" -o "$out" "$url")"; then
                return 0
            fi
            if [[ $attempt -ge $MAX_RETRIES || ! "$status" =~ ^(000|429|5[0-9][0-9])$ ]]; then
                rm -f "$out"
                return 1
            fi
            attempt=$((attempt + 1))
            sleep "$RETRY_DELAY"
        done
    }

    # print the 40-hex commit SHA template-repo main points at. The
    # API allows 60 unauthenticated requests an hour per IP, which a
    # shared CI runner or NAT can use up, so a GH_TOKEN or GITHUB_TOKEN
    # in the environment is sent along when one is set (#522 review).
    # The header goes through a 0600 file (curl -H @file) so the token
    # never shows up in the process list, and only api.github.com
    # ever receives it
    resolve_template_sha() {
        local out="$scratch/main.sha" sha="" token="${GH_TOKEN:-${GITHUB_TOKEN:-}}"
        local -a auth=()
        if [[ -n "$token" ]]; then
            (umask 077 && printf 'Authorization: Bearer %s\n' "$token" >"$scratch/auth.header")
            auth=(-H "@$scratch/auth.header")
        fi
        fetch_with_retry "https://api.github.com/repos/$TEMPLATE_REPO/commits/main" "$out" \
            -H 'Accept: application/vnd.github.sha' "${auth[@]+"${auth[@]}"}" || return 1
        sha="$(tr -d '[:space:]' <"$out")"
        [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || return 1
        printf '%s\n' "$sha"
    }

    # the manifest's current checksum for the hook; prints nothing for
    # a manifest with no (or more than one) is_latest hook entry
    latest_hook_checksum() {
        jq -r --arg p "$HOOK_PATH" \
            '[.hooks[$p].versions[]? | select(.is_latest == true) | .checksum] | if length == 1 then .[0] else empty end' \
            "$1" 2>/dev/null || true
    }

    # the version label of a known hook checksum; exits 1 for an
    # unknown checksum (a known one may still carry an empty label)
    hook_version_of() {
        jq -er --arg p "$HOOK_PATH" --arg c "$2" \
            'first(.hooks[$p].versions[]? | select(.checksum == $c) | .version) // error("unknown")' \
            "$1" 2>/dev/null
    }

    scratch="$(mktemp -d)"
    temp_hook="$HOOK_PATH.download-tmp"
    trap 'rm -rf "$scratch"; rm -f "$temp_hook"' EXIT

    if [[ ! -f "$HOOK_PATH" ]]; then
        if ! have_verify_tools; then
            echo "{{RED}}Error: $HOOK_PATH is missing, and downloading it needs curl, jq, and sha256sum or shasum on PATH{{NORMAL}}"
            echo "{{YELLOW}}curl fetches the hook from template-repo and jq + sha256 verify it ('just update_from_template' requires the same tools){{NORMAL}}"
            exit 1
        fi

        # refuse <reason> [advice]: nothing is installed and
        # core.hooksPath is never set (the EXIT trap removes the temp
        # files). The default advice fits the network failures; the
        # refusals a retry cannot fix pass their own
        CHECKOUT="a fini-net/template-repo checkout"
        refuse() {
            echo "{{RED}}Error: not installing $HOOK_PATH from template-repo: $1{{NORMAL}}"
            echo "{{YELLOW}}${2:-Check connectivity and retry, or copy the hook from $CHECKOUT}{{NORMAL}}"
            exit 1
        }

        mkdir -p .githooks
        TEMPLATE_SHA="$(resolve_template_sha)" \
            || refuse "could not resolve template-repo main to a commit"
        RAW_URL="https://raw.githubusercontent.com/$TEMPLATE_REPO/$TEMPLATE_SHA"
        SHORT_SHA="${TEMPLATE_SHA:0:12}"

        fetch_with_retry "$RAW_URL/.just/CHECKSUMS.json" "$scratch/CHECKSUMS.json" \
            || refuse "could not download .just/CHECKSUMS.json at $SHORT_SHA"
        EXPECTED_SUM="$(latest_hook_checksum "$scratch/CHECKSUMS.json")"
        [[ -n "$EXPECTED_SUM" ]] \
            || refuse "the manifest at $SHORT_SHA lists no current checksum for $HOOK_PATH" \
                "That manifest predates hook verification (gh-process v12.6) or is malformed, so there is nothing to verify the hook against - retrying will not help until template-repo main carries one. Copy the hook from $CHECKOUT instead"

        fetch_with_retry "$RAW_URL/$HOOK_PATH" "$temp_hook" \
            || refuse "could not download $HOOK_PATH at $SHORT_SHA"
        [[ -s "$temp_hook" ]] || refuse "the download is empty"
        [[ "$(head -c 2 "$temp_hook")" == '#!' ]] \
            || refuse "the download is not a script (it does not start with #!)" \
                "Something between you and GitHub (a proxy or captive portal) likely answered instead - fix that and retry, or copy the hook from $CHECKOUT"
        ACTUAL_SUM="$(hook_sha256 "$temp_hook")"
        if [[ "$ACTUAL_SUM" != "$EXPECTED_SUM" ]]; then
            echo "{{RED}}checksum mismatch for $HOOK_PATH at $SHORT_SHA{{NORMAL}}"
            echo "  expected: $EXPECTED_SUM"
            echo "  actual:   $ACTUAL_SUM"
            refuse "the download does not match the CHECKSUMS.json manifest" \
                "The hook was altered in transit or the template's manifest is wrong - do not install it by hand from this download; retry, and if it persists report it at https://github.com/$TEMPLATE_REPO/issues (copy the hook from $CHECKOUT meanwhile)"
        fi

        HOOK_VERSION="$(hook_version_of "$scratch/CHECKSUMS.json" "$ACTUAL_SUM" || true)"
        chmod +x "$temp_hook"
        mv "$temp_hook" "$HOOK_PATH"
        echo "{{GREEN}}✓ downloaded $HOOK_PATH - it matches the template manifest (template ${HOOK_VERSION:-unlabeled version} at $SHORT_SHA){{NORMAL}}"
        echo "  sha256: $ACTUAL_SUM"
        echo "{{YELLOW}}commit it so the checkout carries it: git add $HOOK_PATH{{NORMAL}}"
        echo "{{YELLOW}}(delete the file and re-run to re-fetch the current template version){{NORMAL}}"
    else
        if [[ ! -x "$HOOK_PATH" ]]; then
            # present but not executable: fix the bit, never overwrite
            # local changes
            chmod +x "$HOOK_PATH"
            echo "{{GREEN}}✓ chmod +x $HOOK_PATH{{NORMAL}}"
        fi

        # Advisory only (#511): say whether the hook on disk is the
        # current template version, an older one, or none at all. The
        # sync never carries .githooks/, so a committed copy otherwise
        # goes stale silently. Nothing here changes the file or the
        # exit code - any failure is a one-line note
        SKIP_NOTE="{{YELLOW}}Note: could not check $HOOK_PATH against the template manifest"
        if ! have_verify_tools; then
            echo "$SKIP_NOTE (needs curl, jq, and sha256sum or shasum){{NORMAL}}"
        elif ! TEMPLATE_SHA="$(resolve_template_sha)"; then
            echo "$SKIP_NOTE (could not resolve template-repo main){{NORMAL}}"
        elif ! fetch_with_retry "https://raw.githubusercontent.com/$TEMPLATE_REPO/$TEMPLATE_SHA/.just/CHECKSUMS.json" "$scratch/CHECKSUMS.json"; then
            echo "$SKIP_NOTE (could not download the manifest){{NORMAL}}"
        else
            LATEST_SUM="$(latest_hook_checksum "$scratch/CHECKSUMS.json")"
            LOCAL_SUM="$(hook_sha256 "$HOOK_PATH")"
            if [[ -z "$LATEST_SUM" ]]; then
                echo "$SKIP_NOTE (the manifest lists no current hook checksum){{NORMAL}}"
            elif [[ "$LOCAL_SUM" == "$LATEST_SUM" ]]; then
                echo "{{GREEN}}✓ $HOOK_PATH matches the current template version{{NORMAL}}"
            elif OLD_VERSION="$(hook_version_of "$scratch/CHECKSUMS.json" "$LOCAL_SUM")"; then
                echo "{{YELLOW}}Note: $HOOK_PATH is an older template version (${OLD_VERSION:-unlabeled}) - delete it and re-run 'just hooks_install' to fetch the current one{{NORMAL}}"
            else
                echo "{{YELLOW}}Note: $HOOK_PATH matches no template version (locally modified or unknown) - left as is{{NORMAL}}"
            fi
        fi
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

    echo "{{BLUE}}pre-commit now runs 'just shellcheck' on commits touching justfile, .just/, or .shellcheckrc{{NORMAL}}"
    echo "{{BLUE}}The hook decides from the staged diff, but the lint examines the working tree - with partial staging (git add -p) the commit may not be exactly what was linted{{NORMAL}}"

# remove the core.hooksPath wiring (the tracked .githooks/ files stay)
[group('Process')]
hooks_uninstall:
    #!/usr/bin/env bash
    set -euo pipefail # strict mode

    # Scope the probe to --local: the unqualified --get also reads
    # global/system config, and 'git config --unset' writes the local
    # scope only - so a value that lives globally would make the
    # unset exit 5 under set -e with a confusing error, the exact
    # crash the #483 review round 2 flagged. A bare '--local --get'
    # exits 1 when the local value is unset - handled case per the
    # #326/#327 convention.
    EXISTING_HOOKS_PATH="$(git config --local --get core.hooksPath 2>/dev/null || true)"

    # Unset only what this template installed. The mirror of
    # hooks_install's clobber guard: a repo-local value pointing
    # somewhere else is somebody else's setup (husky, lefthook), and
    # unsetting it would silently disable that tooling - so recognize
    # it, leave it alone, and say how to remove it manually. Same
    # normalization as install: './.githooks' and an absolute path to
    # this repo's .githooks are ours, not a foreign setup.
    if [[ -z "$EXISTING_HOOKS_PATH" ]]; then
        echo "{{BLUE}}Nothing to uninstall: core.hooksPath is not set for this repo{{NORMAL}}"
        GLOBAL_HOOKS_PATH="$(git config --global --get core.hooksPath 2>/dev/null || true)"
        if [[ -n "$GLOBAL_HOOKS_PATH" ]]; then
            echo "{{BLUE}}Note: a global core.hooksPath ('$GLOBAL_HOOKS_PATH') remains - this repo never overrode it{{NORMAL}}"
        fi
        exit 0
    fi
    NORM_HOOKS_PATH="${EXISTING_HOOKS_PATH#./}"
    REPO_HOOKS_ABS="$(git rev-parse --show-toplevel)/.githooks"
    if [[ "$NORM_HOOKS_PATH" == "$REPO_HOOKS_ABS" ]]; then
        NORM_HOOKS_PATH=".githooks"
    fi
    if [[ "$NORM_HOOKS_PATH" != ".githooks" ]]; then
        echo "{{YELLOW}}core.hooksPath is set to '$EXISTING_HOOKS_PATH' - not this template's .githooks, leaving it alone{{NORMAL}}"
        echo "{{YELLOW}}To remove it anyway: git config --local --unset core.hooksPath{{NORMAL}}"
        exit 0
    fi
    git config --local --unset core.hooksPath
    echo "{{GREEN}}✓ git hooks uninstalled (repo-local core.hooksPath unset){{NORMAL}}"
