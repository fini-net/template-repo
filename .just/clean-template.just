# .just/clean-template.just

# clean debris out of template
[group('Utility')]
clean_template: _clean_readme _clean_support _clean_repo_toml _clean_gitattributes _remove_template_files

# generate a clean README
# No [no-cd]: like every other recipe these run at the justfile directory
# (repo root), so the relative paths they touch (README.md, .repo.toml,
# .just/lib/*) are correct no matter where clean_template is invoked from.
[group('Utility')]
_clean_readme: _on_a_branch
    #!/usr/bin/env bash
    set -euo pipefail # strict mode without tracing

    # Shared org/repo extraction (#420). The previous inline sed produced
    # an empty org for HTTPS remotes, which silently broke the README
    # badges; the helper handles SSH and HTTPS alike.
    source .just/lib/repo_urls.sh
    if ! GITHUB_ORG_REPO=$(origin_org_repo); then
        echo "{{RED}}Error: cannot determine org/repo from the git origin remote{{NORMAL}}"
        exit 1
    fi
    read -r GITHUB_ORG GITHUB_REPO <<<"$GITHUB_ORG_REPO"
    echo "org={{BLUE}}$GITHUB_ORG{{NORMAL}}"

    echo "repo={{BLUE}}$GITHUB_REPO{{NORMAL}}"

    cat > README.md << END_OF_HEREDOC
    # ${GITHUB_REPO}

    ![GitHub Issues](https://img.shields.io/github/issues/${GITHUB_ORG}/${GITHUB_REPO})
    ![GitHub Pull Requests](https://img.shields.io/github/issues-pr/${GITHUB_ORG}/${GITHUB_REPO})
    ![GitHub License](https://img.shields.io/github/license/${GITHUB_ORG}/${GITHUB_REPO})
    ![GitHub watchers](https://img.shields.io/github/watchers/${GITHUB_ORG}/${GITHUB_REPO})

    A good starting place for something. (TODO)

    ## Contributing

    - [Code of Conduct](.github/CODE_OF_CONDUCT.md)
    - [Contributing Guide](.github/CONTRIBUTING.md) includes a step-by-step guide to our
        [development process](.github/CONTRIBUTING.md#development-process).

    ## Support & Security

    - [Getting Support](.github/SUPPORT.md)
    - [Security Policy](.github/SECURITY.md)
    END_OF_HEREDOC

# repoint .github/SUPPORT.md's issue-tracker URLs at this repo (from
# the git origin remote). The template's SUPPORT.md hardcodes its own
# tracker in absolute URLs (GitHub cannot resolve repo-relative links
# to the issue tracker), and a fork that never rewrites them ships a
# support file that sends its users to fini-net/template-repo - bugs
# get filed in the wrong place, or nobody notices at all (#466).
# URL-only rewrite via repoint_support_md: the surrounding prose is
# deliberately per-repo customizable, so unlike _clean_readme this
# must not regenerate the whole file.
# No [no-cd] - runs at the repo root like the rest of clean_template
[group('Utility')]
_clean_support: _on_a_branch
    #!/usr/bin/env bash
    set -euo pipefail # strict mode without tracing

    if [[ ! -f .github/SUPPORT.md ]]; then
        echo "{{YELLOW}}.github/SUPPORT.md not found - skipping support URL repoint{{NORMAL}}"
    else
        source .just/lib/repo_urls.sh
        if ! GITHUB_ORG_REPO=$(origin_org_repo); then
            echo "{{RED}}Error: cannot determine org/repo from the git origin remote{{NORMAL}}"
            exit 1
        fi
        read -r GITHUB_ORG GITHUB_REPO <<<"$GITHUB_ORG_REPO"
        echo "org={{BLUE}}$GITHUB_ORG{{NORMAL}} repo={{BLUE}}$GITHUB_REPO{{NORMAL}}"

        echo "{{BLUE}}Repointing .github/SUPPORT.md at this repo...{{NORMAL}}"
        repoint_support_md .github/SUPPORT.md "$GITHUB_ORG" "$GITHUB_REPO" > .github/SUPPORT.md.tmp
        # A surviving template URL means the rewrite did not take at
        # all - refuse to ship a support file that misdirects users
        # (same verify-then-fail shape as _clean_repo_toml). Anchored
        # on the exact prefix the sed rewrites, so check and rewrite
        # agree and a rewrite that could not take fails loudly
        if grep -qF "https://github.com/fini-net/template-repo/issues" .github/SUPPORT.md.tmp; then
            rm -f .github/SUPPORT.md.tmp
            echo "{{RED}}Error: failed to repoint issue URLs in .github/SUPPORT.md{{NORMAL}}"
            echo "{{YELLOW}}  If you already ran the search-and-replace step from CLAUDE.md, it{{NORMAL}}"
            echo "{{YELLOW}}  rewrote the template URL this recipe looks for - fix the links by hand{{NORMAL}}"
            exit 1
        fi
        mv .github/SUPPORT.md.tmp .github/SUPPORT.md
    fi

# repoint .repo.toml [urls] at this repo (from the git origin remote) and
# sync its description/topics from GitHub. Must run before
# _remove_template_files, which deletes this file; clean_template's
# dependency order enforces that. Derived repos used to keep the
# template's URLs here, which made cue-sync-from-github fetch the
# template's metadata - silently, since cue-verify read the same stale
# URL. See #420.
[group('Utility')]
_clean_repo_toml: _on_a_branch
    #!/usr/bin/env bash
    set -euo pipefail # strict mode without tracing

    source .just/lib/repo_urls.sh
    if ! GITHUB_ORG_REPO=$(origin_org_repo); then
        echo "{{RED}}Error: cannot determine org/repo from the git origin remote{{NORMAL}}"
        exit 1
    fi
    read -r GITHUB_ORG GITHUB_REPO <<<"$GITHUB_ORG_REPO"
    echo "org={{BLUE}}$GITHUB_ORG{{NORMAL}} repo={{BLUE}}$GITHUB_REPO{{NORMAL}}"

    if [[ ! -f .repo.toml ]]; then
        echo "{{YELLOW}}.repo.toml not found - skipping URL repoint{{NORMAL}}"
    else
        echo "{{BLUE}}Repointing .repo.toml [urls] at this repo...{{NORMAL}}"
        EXPECTED_SSH="git@github.com:$GITHUB_ORG/$GITHUB_REPO.git"
        EXPECTED_WEB_URL="https://github.com/$GITHUB_ORG/$GITHUB_REPO"
        repointed_repo_toml .repo.toml "$GITHUB_ORG" "$GITHUB_REPO" > .repo.toml.tmp
        # Both keys must land - the transform inserts a missing partner,
        # so a failure here means the rewrite did not take at all
        if ! grep -qF "git_ssh = \"$EXPECTED_SSH\"" .repo.toml.tmp \
            || ! grep -qF "web_url = \"$EXPECTED_WEB_URL\"" .repo.toml.tmp; then
            rm -f .repo.toml.tmp
            echo "{{RED}}Error: failed to repoint [urls] in .repo.toml{{NORMAL}}"
            exit 1
        fi
        mv .repo.toml.tmp .repo.toml

        cue vet .repo.toml docs/repo-toml.cue
    fi

    # A fresh repo has zero GitHub topics, but the CUE schema requires at
    # least one, so the sync below would fail cue vet and roll back. Seed
    # a placeholder topic so the first sync can pass; replace it with
    # real topics on GitHub and re-run 'just cue-sync-from-github'.
    if GH_DATA=$(gh api "repos/$GITHUB_ORG/$GITHUB_REPO" 2>/dev/null); then
        TOPIC_COUNT=$(echo "$GH_DATA" | jq -r '.topics | length')
        if [[ "$TOPIC_COUNT" -eq 0 ]]; then
            echo "{{YELLOW}}No GitHub topics - adding 'placeholder' topic{{NORMAL}}"
            if gh api -X PUT "repos/$GITHUB_ORG/$GITHUB_REPO/topics" -f 'names[]=placeholder' >/dev/null; then
                echo "{{YELLOW}}  Replace it with real topics on GitHub, then run 'just cue-sync-from-github'{{NORMAL}}"
            else
                echo "{{YELLOW}}Warning: could not add placeholder topic (gh api failed){{NORMAL}}"
            fi
        fi
    else
        echo "{{YELLOW}}Warning: cannot read GitHub topics - skipping placeholder topic step{{NORMAL}}"
    fi

    # Fill description and topics from this repo's real GitHub metadata.
    # Best-effort: a brand-new repo may have no GitHub description yet,
    # which the schema requires, so a failed sync warns instead of
    # failing the whole cleanup.
    echo "{{BLUE}}Syncing description and topics from GitHub...{{NORMAL}}"
    if ! just cue-sync-from-github; then
        echo "{{YELLOW}}Warning: metadata sync did not complete.{{NORMAL}}"
        echo "{{YELLOW}}  A brand-new repo usually needs a GitHub description first.{{NORMAL}}"
        echo "{{YELLOW}}  Set one on GitHub, then run: just cue-sync-from-github{{NORMAL}}"
    fi

# mark .just/ as vendored in .gitattributes so GitHub's language
# statistics ignore the template modules - in a derived repo they are
# vendored third-party tooling, not the repo's own language, and
# without the attribute they pollute the language bar (a Perl/HTML
# repo shows a "Just" slice from the template recipes, for example).
# The ** glob is required: gitattributes patterns use fnmatch
# FNM_PATHNAME semantics, so a single-star .just/* pattern does not
# cross into .just/lib/. The template repo itself does not carry the
# line - there .just IS the product - so it is added at fork time,
# not shipped. Added after _clean_repo_toml: the metadata sync and
# the vendored marking are both best-effort tail work; either can be
# revisited by hand.
# No [no-cd] - runs at the repo root like the rest of clean_template
[group('Utility')]
_clean_gitattributes: _on_a_branch
    #!/usr/bin/env bash
    set -euo pipefail # strict mode without tracing

    # The value is anchored on both ends ([[:space:]]+ before,
    # [[:space:]] or EOL after) so a line that *un-vendors* the tree -
    # `.just/** -linguist-vendored` or `linguist-vendored=false` -
    # cannot read as vendored. A leading / is accepted because a
    # pattern that already contains a slash is directory-anchored
    # either way - `/.just/** linguist-vendored` is a common spelling
    # in the wild (#492)
    if grep -qE '^[[:space:]]*/?\.just/\*\*[[:space:]]+linguist-vendored([[:space:]]|$)' .gitattributes 2>/dev/null; then
        echo ".just/** already marked linguist-vendored in .gitattributes"
    else
        echo "{{BLUE}}Marking .just/** as linguist-vendored in .gitattributes...{{NORMAL}}"
        if [[ -f .gitattributes ]]; then
            printf '\n# .just/ modules are vendored template tooling - keep them out of\n# GitHub language statistics (added by clean_template)\n.just/** linguist-vendored\n' >> .gitattributes
        else
            printf '# .gitattributes\n\n# .just/ modules are vendored template tooling - keep them out of\n# GitHub language statistics (added by clean_template)\n.just/** linguist-vendored\n' > .gitattributes
        fi
        echo "{{YELLOW}}  (this keeps the vendored just recipes out of GitHub's language stats){{NORMAL}}"
    fi

# remove template-specific files
# NOTE: Files removed here must also be listed in CLEANED_FILES in
# .just/lib/generate_checksums.sh. checksums_generate cross-checks the two
# and fails on drift (#381), so update both sides in the same change. The
# guard extracts double-quoted literal rm paths only, so removals must
# keep the rm -f "literal path" form, one path per rm call (rm -rf
# likewise); single-quoted, unquoted, or variable arguments cannot be
# tracked and fail the guard.
# No [no-cd] - runs at the repo root like the rest of clean_template
[group('Utility')]
_remove_template_files: _on_a_branch
    #!/usr/bin/env bash
    set -euo pipefail # strict mode without tracing

    echo "{{YELLOW}}Removing template-specific files...{{NORMAL}}"

    # Remove banner PNG if it exists
    if [[ -f "docs/template-repo-banner.png" ]]; then
        echo "Removing docs/template-repo-banner.png"
        rm -f "docs/template-repo-banner.png"
        # Remove docs directory if empty
        if [[ -d "docs" && -z "$(ls -A docs)" ]]; then
            echo "Removing empty docs directory"
            rmdir docs
        fi
    fi

    # Remove testing infrastructure
    if [[ -f ".just/testing.just" ]]; then
        echo "Removing .just/testing.just"
        rm -f ".just/testing.just"
    fi

    if [[ -d ".just/test" ]]; then
        echo "Removing .just/test directory"
        rm -rf ".just/test"
    fi

    if [[ -f ".github/workflows/pr-body-tests.yml" ]]; then
        echo "Removing .github/workflows/pr-body-tests.yml"
        rm -f ".github/workflows/pr-body-tests.yml"
    fi

    if [[ -f ".github/workflows/checksums-verify.yml" ]]; then
        echo "Removing .github/workflows/checksums-verify.yml"
        rm -f ".github/workflows/checksums-verify.yml"
    fi

    if [[ -f ".github/workflows/cue-sync-tests.yml" ]]; then
        echo "Removing .github/workflows/cue-sync-tests.yml"
        rm -f ".github/workflows/cue-sync-tests.yml"
    fi

    if [[ -f ".github/workflows/template-sync.yml" ]]; then
        echo "Removing .github/workflows/template-sync.yml"
        rm -f ".github/workflows/template-sync.yml"
    fi

    if [[ -f ".github/workflows/wait-for-copilot-tests.yml" ]]; then
        echo "Removing .github/workflows/wait-for-copilot-tests.yml"
        rm -f ".github/workflows/wait-for-copilot-tests.yml"
    fi

    # Coverage is template-only: the suites kcov traces are removed
    # above, so a coverage workflow would have nothing to run, and the
    # codecov config is tuned to this repo's report scope and statuses
    if [[ -f ".github/workflows/codecov.yml" ]]; then
        echo "Removing .github/workflows/codecov.yml"
        rm -f ".github/workflows/codecov.yml"
    fi

    if [[ -f "codecov.yml" ]]; then
        echo "Removing codecov.yml"
        rm -f "codecov.yml"
    fi

    # Remove test scripts
    if [[ -f ".just/lib/pr_body_test.sh" ]]; then
        echo "Removing .just/lib/pr_body_test.sh"
        rm -f ".just/lib/pr_body_test.sh"
    fi

    if [[ -f ".just/lib/template_sync_test.sh" ]]; then
        echo "Removing .just/lib/template_sync_test.sh"
        rm -f ".just/lib/template_sync_test.sh"
    fi

    if [[ -f ".just/lib/cue_sync_test.sh" ]]; then
        echo "Removing .just/lib/cue_sync_test.sh"
        rm -f ".just/lib/cue_sync_test.sh"
    fi

    if [[ -f ".just/lib/asciinema_cache_test.sh" ]]; then
        echo "Removing .just/lib/asciinema_cache_test.sh"
        rm -f ".just/lib/asciinema_cache_test.sh"
    fi

    if [[ -f ".just/lib/repo_urls_test.sh" ]]; then
        echo "Removing .just/lib/repo_urls_test.sh"
        rm -f ".just/lib/repo_urls_test.sh"
    fi

    if [[ -f ".just/lib/wait_for_copilot_test.sh" ]]; then
        echo "Removing .just/lib/wait_for_copilot_test.sh"
        rm -f ".just/lib/wait_for_copilot_test.sh"
    fi

    if [[ -f ".just/lib/repo_toml_stub_test.sh" ]]; then
        echo "Removing .just/lib/repo_toml_stub_test.sh"
        rm -f ".just/lib/repo_toml_stub_test.sh"
    fi

    if [[ -f ".just/lib/compliance_test.sh" ]]; then
        echo "Removing .just/lib/compliance_test.sh"
        rm -f ".just/lib/compliance_test.sh"
    fi

    if [[ -f ".just/lib/shellcheck_stamp_test.sh" ]]; then
        echo "Removing .just/lib/shellcheck_stamp_test.sh"
        rm -f ".just/lib/shellcheck_stamp_test.sh"
    fi

    # Remove the hooks_install provisioning harness (the hooks recipes
    # themselves stay - they are derived-repo tools, and the download
    # path they gained in #493 is exactly for derived repos)
    if [[ -f ".just/lib/hooks_test.sh" ]]; then
        echo "Removing .just/lib/hooks_test.sh"
        rm -f ".just/lib/hooks_test.sh"
    fi

    # Remove the tracked-file byte-stability guard and its harness -
    # the Checksums Verification workflow that runs it is template-only
    # and is removed above (#513)
    if [[ -f ".just/lib/tracked_file_bytes.sh" ]]; then
        echo "Removing .just/lib/tracked_file_bytes.sh"
        rm -f ".just/lib/tracked_file_bytes.sh"
    fi
    if [[ -f ".just/lib/tracked_file_bytes_test.sh" ]]; then
        echo "Removing .just/lib/tracked_file_bytes_test.sh"
        rm -f ".just/lib/tracked_file_bytes_test.sh"
    fi

    # Remove the coverage remap and its harness - only the template's
    # coverage recipe (testing.just, removed above) calls it (#514)
    if [[ -f ".just/lib/coverage_remap.sh" ]]; then
        echo "Removing .just/lib/coverage_remap.sh"
        rm -f ".just/lib/coverage_remap.sh"
    fi
    if [[ -f ".just/lib/coverage_remap_test.sh" ]]; then
        echo "Removing .just/lib/coverage_remap_test.sh"
        rm -f ".just/lib/coverage_remap_test.sh"
    fi

    # Remove the template-only manifest generator - it walks
    # template-repo's git history, which derived repos don't have, so
    # forcing it there would mint a bogus local CHECKSUMS.json (undoing
    # the #448 cleanup). Nothing in the sync machinery needs it
    # locally: every sync recipe fetches the remote manifest directly,
    # and the checksums_generate recipe guards on its absence (#465)
    if [[ -f ".just/lib/generate_checksums.sh" ]]; then
        echo "Removing .just/lib/generate_checksums.sh"
        rm -f ".just/lib/generate_checksums.sh"
    fi

    # Remove the squash preview - it drives generate_checksums.sh, so it
    # goes with it, and the _checksums_autoregen hook guards on its
    # absence (#202)
    if [[ -f ".just/lib/checksums_preview.sh" ]]; then
        echo "Removing .just/lib/checksums_preview.sh"
        rm -f ".just/lib/checksums_preview.sh"
    fi

    # Remove the reclean test harness (the reclean recipe itself stays
    # in template-sync.just - it is a derived-repo tool)
    if [[ -f ".just/lib/reclean_test.sh" ]]; then
        echo "Removing .just/lib/reclean_test.sh"
        rm -f ".just/lib/reclean_test.sh"
    fi

    # Remove the template manifest - derived repos fetch the remote one on
    # every sync (template_update.sh curls the template URL), so this local
    # snapshot went stale at fork time (#448)
    if [[ -f ".just/CHECKSUMS.json" ]]; then
        echo "Removing .just/CHECKSUMS.json"
        rm -f ".just/CHECKSUMS.json"
    fi

    # Remove the template release history - nothing in a derived repo reads
    # it, it is not CHECKSUMS-tracked so it never flows via
    # update_from_template, and the '# PR create vX.Y' header in
    # gh-process.just (which does flow) records the fork point live (#448)
    if [[ -f ".just/RELEASE_NOTES.md" ]]; then
        echo "Removing .just/RELEASE_NOTES.md"
        rm -f ".just/RELEASE_NOTES.md"
    fi

    # Remove this cleanup script after use
    if [[ -f ".just/clean-template.just" ]]; then
        echo "Removing .just/clean-template.just"
        rm -f ".just/clean-template.just"
    fi

    if [[ -f "justfile" ]]; then
        # Detection and strip share one anchored, quoted pattern, so
        # the echo only prints when a line will actually be removed.
        # just import paths are quoted string literals - requiring
        # the quotes keeps lines that merely mention the template
        # path in a trailing comment from being flagged or stripped
        if grep -qE "^[[:space:]]*import\??[[:space:]]+['\"]\.just\/clean-template\.just['\"]" justfile; then
            echo "Removing clean-template.just import from justfile"
            sed -i.tmp -E "/^[[:space:]]*import\??[[:space:]]+['\"]\.just\/clean-template\.just['\"]/d" justfile
            rm -f justfile.tmp
        fi
    fi

    # Remove testing import from main justfile
    if [[ -f "justfile" ]]; then
        # Same anchored, quoted pattern as the clean-template strip
        if grep -qE "^[[:space:]]*import\??[[:space:]]+['\"]\.just\/testing\.just['\"]" justfile; then
            echo "Removing testing.just import from justfile"
            sed -i.tmp -E "/^[[:space:]]*import\??[[:space:]]+['\"]\.just\/testing\.just['\"]/d" justfile
            rm -f justfile.tmp
        fi
    fi

    echo "{{GREEN}}Template cleanup completed!{{NORMAL}}"
