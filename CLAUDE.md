# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository Purpose

This is a GitHub repository template that implements best practices for open source projects. It's designed to be cloned and customized for new repositories. The template includes GitHub community standards compliance, automated workflows, and a command-line driven development process.

## Development Workflow

This repo uses `just` (command runner) for all development tasks. The workflow is entirely command-line based using `just` and the GitHub CLI (`gh`).

### Standard development cycle

> **AI agents:** Do not run `just pr`. Hand off to the user so they can review and create the PR themselves.

0. (once per clone, optional) `just hooks_install` - Install the tracked `.githooks/pre-commit` via `core.hooksPath`; it runs `just shellcheck` on commits that touch `justfile` or `.just/`, and the stamp it leaves lets the PR-time lint skip
1. `just branch <name>` - Create a new feature branch (format: `$USER/YYYY-MM-DD-<name>`)
2. Make changes and commit. The first commit on a branch must start with an emoji followed by a `[topic_area]` tag (e.g., `🚀 [docs] update CLAUDE.md`, `🐛 [fix] correct typo`). The emoji is a free choice by the committer — the only recipe that picks one is the `_pr-hook` manifest regeneration (see [Versioning `.just/*` changes](#versioning-just-changes)). This first commit message becomes the PR title.
    - For changes to a CHECKSUMS-tracked `.just/*` file: also bump the version and add a release-notes entry, as described in [Versioning `.just/*` changes](#versioning-just-changes). The manifest regeneration is automatic.
3. `just pr` - Create PR, push changes, and watch checks
4. `just merge` - Squash merge PR, delete branch, return to main, and pull latest
5. `just sync` - Return to main branch and pull latest (escape hatch)

### AI Review Workflows

> **AI agents:** Do not run `just pr`. Hand off to the user so they can review and create the PR themselves.

**Copilot Review:**

1. User runs `just pr` - Create PR (triggers initial Copilot review if enabled)
2. Make changes based on review feedback
3. `just copilot_refresh` - Request fresh review after changes
4. `just copilot_pick` - Browse suggestions interactively using gum
5. Address suggestions and iterate

**Claude Review:**

1. User runs `just pr` - Create PR (triggers initial Claude review if enabled)
2. `just claude_review` - View Claude's latest PR code review comments
3. Make changes based on review feedback
4. Iterate as needed

### Additional commands

- `just` or `just list` - Show all available recipes
- `just prweb` - Open current PR in browser
- `just again` - Push changes, update PR description, and watch GHAs
- `just pr_update` - Update the "Done" section of PR description with current commits
- `just pr_verify` - Add or append to "Verify" section from stdin (with timestamp)
- `just copilot_pick` - Interactively browse and select Copilot PR review suggestions using gum
- `just copilot_refresh` - Request a new Copilot review on current PR
- `just claude_review` - View Claude's latest PR code review comments
- `just pr_body_test` - Test PR body update logic
- `just template_sync_test` - Test template sync logic
- `just wait_for_copilot_test` - Test the shared Copilot-wait state machine
- `just cue_sync_test` - Test cue-sync-from-github awk logic
- `just repo_urls_test` - Test repo URL extraction and `[urls]` repointing
- `just asciinema_cache_test` - Test the asciinema cache ignore guard
- `just repo_toml_stub_test` - Test repo-toml stub sandboxing and check sentinel
- `just compliance_test` - Test `compliance_check` heuristics (patterns extracted live from `compliance.just`)
- `just reclean_test` - Test the reclean audit: cleaned-file detection, import lines, vendored attribute (including leading-slash patterns), SUPPORT.md sweep, charter refusal, per-finding `each` mode (driven through the real `reclean` recipe)
- `just tracked_file_bytes_test` - Test the tracked-file byte-stability guard (`tracked_file_bytes.sh`, #513)
- `just coverage_remap_test` - Test the coverage remap that credits sandboxed copies to their source files (#514)
- `just coverage` - Run all test suites under kcov and merge a Codecov-ready report, with hits on sandboxed copies credited to the source files (requires `kcov` and bash 4.2+ on PATH)
- `just release <version>` - Create a GitHub release with auto-generated notes
- `just release_age` - Check how long ago the last release was
- `just clean_template` - Generate a clean README from template (strips template documentation), repoint `.github/SUPPORT.md` issue links at this repo (#466), repoint `.repo.toml` [urls] at this repo and sync its real description/topics from GitHub, mark `.just/**` linguist-vendored in `.gitattributes`, and remove other files that are not required
- `just reclean` - Audit a derived repo for template debris (leftover cleaned files, stale justfile imports, missing vendored attribute, stale SUPPORT.md links) and offer to fix what it finds; takes an optional local-manifest path argument, and the `each` token switches the single all-or-nothing y/N to one prompt per finding
- `just compliance_check` - Run custom repo compliance checks
- `just shellcheck` - Run shellcheck on all bash scripts in just recipes (skips when `.cache/shellcheck.stamp` is fresh; the pre-commit hook and PR-time `_pr-hook` share the stamp)
- `just shellcheck_fresh` - Bust the stamp and run the full shellcheck lint
- `just hooks_install` - Install the tracked `.githooks/` pre-commit hook via `core.hooksPath`
- `just hooks_uninstall` - Unset `core.hooksPath` (the tracked `.githooks/` files stay)
- `just cue-verify` - Verify `.repo.toml` validity and flag configuration
- `just cue-sync-from-github` - Sync description and topics from GitHub API into `.repo.toml`
- `just repo_toml_generate` - Generate shell variables from `.repo.toml`
- `just repo_toml_check` - Check if generated file is up-to-date
- `just claude_permissions_sort` - Sort Claude Code permissions in canonical order
- `just claude_permissions_check` - Check Claude Code permissions structure
- `just utcdate` - Print UTC date in ISO format (used in branch names)
- `just checksums_generate` - Generate versioned checksums from git history (template-repo only)
- `just checksums_verify` - Check local .just files against template versions
- `just checksums_diff <file>` - Show diff between local and latest template version
- `just update_from_template` - Update .just modules from template-repo (safe, preserves local mods)

## Architecture

### Modular justfile structure

The main `justfile` imports twelve modules:

- `.just/compliance.just` - Custom compliance checks for repo health (validates all GitHub community standards)
- `.just/gh-process.just` - Git/GitHub workflow automation (core PR lifecycle)
- `.just/pr-hook.just` - Optional pre-PR hooks for project-specific automation (e.g., Hugo rebuilds)
- `.just/shellcheck.just` - Shellcheck linting for bash scripts in just recipes (stamp-cached via `.just/lib/shellcheck_stamp.sh`)
- `.just/hooks.just` - Git hook management: installs the tracked `.githooks/pre-commit` (which runs the stamp-aware shellcheck) via `core.hooksPath`; when the hook file is missing (derived repos never receive `.githooks/` through the sync), downloads it from template-repo and verifies it against the manifest's `hooks` section at one resolved commit before enabling it (#493, #511); an existing hook is never overwritten but gets a current/older/modified verdict
- `.just/cue-verify.just` - File format validation using Cue
- `.just/claude.just` - Claude Code permission management
- `.just/copilot.just` - GitHub Copilot integration recipes (interactive suggestion picker, review refresh)
- `.just/repo-toml.just` - Repository metadata extraction and shell variable generation
- `.just/testing.just` - Test recipes for PR body updates and template sync logic
- `.just/template-sync.just` - Template synchronization and update system

### Repository metadata extraction

The `.just/repo-toml.just` module provides shell variable generation:

- **Variable generation** - Exports `.repo.toml` data as sourceable shell variables
- **Automatic derivation** - Computes `ORG_NAME` and `REPO_NAME` from URLs
- **Format conversion** - Handles TOML arrays as both bash arrays and CSV strings
- **Conditional logic** - Enables flag-based feature toggling in recipes

The generated `.just/repo-toml.sh` file is gitignored and regenerated on demand using `just repo_toml_generate`.

### Git/GitHub workflow details

The `.just/gh-process.just` module implements the entire PR lifecycle:

- **Branch creation** - Dated branches with `$USER/YYYY-MM-DD-<name>` format
- **PR creation** - First commit message becomes PR title, all commits listed in "Done" section of PR body
- **Sanity checks** - Prevents empty PRs, enforces branch strategy via hidden recipes (`_on_a_branch`, `_has_commits`, `_main_branch`, `_on_a_pull_request`, `_wait_for_checks`)
- **Check watching** - Polls GitHub checks every 5 seconds with smart waiting (waits up to 30s for checks to start)
- **AI integration** - After PR checks complete, conditionally displays GitHub Copilot and Claude Code review comments based on `.repo.toml` flags (`copilot-review` and `claude-review`)
- **Merge automation** - Squash merge, delete remote branch, return to main, pull latest
- **PR updates** - `pr_update` refreshes the "Done" section with current commits; `pr_verify` adds timestamped verification outputs
- **copilot_pick** - Fetches Copilot PR review suggestions and presents them in an interactive picker (requires gum)

### Repository metadata system

The `.repo.toml` file contains structured metadata:

- **about section** - Description, topics, and license
- **urls section** - Git SSH and web URLs
- **flags section** - Boolean feature flags (claude, claude-review, copilot-review, standard-release, asciinema-record)

The `cue-verify` recipe validates `.repo.toml` in three stages:

1. Cue validates TOML structure and types against `docs/repo-toml.cue` schema
2. Validates flags match actual configuration (checks for required files)
3. Validates GitHub metadata sync (description and topics match GitHub API)

### Shellcheck integration

The `.just/shellcheck.just` module extracts and validates bash scripts:

- **Script extraction** - Uses awk to identify recipes with bash shebangs (`#!/usr/bin/env bash` or `#!/bin/bash`)
- **Automatic detection** - Scans all justfiles in repo (main `justfile` and `.just/*.just`)
- **Temporary file handling** - Creates temporary files for each script and runs shellcheck with `-x -s bash` flags
- **Detailed reporting** - Shows which file and recipe each issue is in, with colored output
- **Exit code** - Returns 1 if issues found, 0 if all scripts pass
- **Result caching** - A fully-clean run writes a fingerprint of the full lint input set to `.cache/shellcheck.stamp` via `.just/lib/shellcheck_stamp.sh`: the justfiles, every `.just/lib/*.sh` script (a deliberate superset of what the extracted recipes actually source - the lint follows `source` lines with `-x`, and over-hashing only costs a redundant full lint), the resolved `.just/repo-toml.sh` and `.shellcheckrc` (explicit absent-tokens when missing), the rc files on the tool's search path outside the repo (ancestor directories, `$HOME`, XDG config), `SHELLCHECK_OPTS`, and the shellcheck version. The next run skips with a printed note when the fingerprint matches, because identical inputs to a deterministic tool cannot produce new failures. The skip check runs after the recipe's repo-toml normalization so it hashes the resolved state, the payload is built through a temp file so a mid-read failure yields no fingerprint at all (a failing or silent hasher is refused the same way - empty output never becomes a fingerprint that could later match an empty stamp), and the recipe captures the fingerprint once before the lint starts and stamps exactly that value on success - so an edit made mid-lint cannot leave a stamp for content the run never examined. `just shellcheck_fresh` forces a full run
- **Pre-commit hook** - `.githooks/pre-commit` (installed by `just hooks_install`, which sets `core.hooksPath`) runs the stamp-aware recipe on commits that stage changes under `justfile`, `.just/`, or `.shellcheckrc` (the trigger pathspec mirrors the fingerprint's input set); the stamp it leaves behind is what lets the PR-time `_pr-hook` lint skip instead of rerunning. The hook is silent for commits that touch none of those, fails closed when `just` is missing from PATH, and never writes a stamp for a failed run. The hook decides from the staged diff, but the lint examines the working tree - with partial staging (`git add -p`) the commit may not be exactly what was linted (the standard pre-commit caveat). `hooks_install` refuses to overwrite a different repo-local `core.hooksPath` (husky, lefthook, etc. - normalizing `./.githooks` and absolute forms of the same directory), notes but does not touch a global `core.hooksPath` (the local write only overrides it per-repo), and warns via `git rev-parse --git-path hooks` when `.git/hooks/` content will stop running (nothing is migrated - the resolved path also works in worktrees and submodules, where `.git` is a file); `hooks_uninstall` probes `--local` so a global-only value prints a note instead of crashing the unset, and refuses to unset a repo-local value it does not recognize as its own `.githooks` (a foreign setup is left alone with a manual-removal hint). `.githooks/` ships with the checkout but is outside the template sync system's `.just/` charter, so `update_from_template` does not carry it. Its files are still recorded in `CHECKSUMS.json`, under a separate top-level `hooks` object (not `files`, which older `template_update.sh` copies would reject as out-of-charter paths), so editing the hook needs the version ceremony. `hooks_install` provisions a missing hook by resolving template-repo `main` to a commit SHA (GitHub API), fetching the manifest and the hook at that SHA with `--max-time` and three retries, and refusing a body that does not start with `#!` or whose sha256 is not the `is_latest` `hooks` entry (#511). When the hook already exists it compares it with the manifest and prints whether it is current, an older named version, or unknown; that check is advisory, so a network failure is a note and never changes the exit code

### Claude Code permission management

The `.just/claude.just` module manages `.claude/settings.local.json`:

- **Canonical sorting** - Groups permissions by type (Bash, WebFetch, WebSearch, Other) and sorts alphabetically within groups
- **Structure validation** - Checks for required JSON structure and permission arrays
- **Backup handling** - Creates backups before modifications and restores on error
- **Permission analytics** - Reports counts and breakdown by permission type

### Standard release workflow

The template includes a standard release workflow controlled by the `standard-release` flag:

- **Default behavior** - When enabled (`standard-release = true`), provides `release` and `release_age` recipes
- **Release creation** - `just release <version>` creates GitHub releases with auto-generated notes
- **Signed assets** - The tag push fires `.github/workflows/release.yml`, which attaches a cosign-signed tarball, checksums, SBOM, GitHub-native attestations, and SLSA-3 provenance to the release (this is what satisfies OpenSSF Scorecard's Signed-Releases check)
- **Release monitoring** - `just release_age` checks release freshness and commit count since last release
- **Custom workflows** - Set `standard-release = false` in `.repo.toml` to disable standard recipes for projects with custom release mechanisms
- **Graceful degradation** - When disabled, recipes display informational messages and exit cleanly (exit 0)

### Template sync system

The `.just/template-sync.just` module enables safe updates from template-repo:

- **Multi-version checksums** - Tracks all historical versions of .just modules in `.just/CHECKSUMS.json`
- **Justfile imports** - The sync only carries `.just/`, and the root `justfile` is each repo's own, so after the file pass `update_from_template` lists every tracked top-level module on disk that `justfile` does not import and asks once before adding its `import? '.just/<name>.just'` line (after the last `.just/` import, or at the end of the file). Anything but `y`, including the end of input, leaves the file alone, prints the lines to add by hand, and exits 1, as `reclean` does for a declined fix. A justfile comment `# update_from_template: skip .just/<name>.just` marks a module as left unimported on purpose. The justfile is found under any of the names `just` accepts (`justfile`, `Justfile`, `.justfile`). The check looks at what is on disk, not at what the run downloaded, so a repo that missed a line on an earlier sync is asked too. A run that replaces `template_update.sh` itself hands off to the new copy for one more pass (#515), which runs the import check in its place so a piped answer reaches the new prompt; `TEMPLATE_UPDATE_HANDOFF` in the environment stops a second handoff, and a first pass with a failed file prints a "sync again" note instead
- **Safe updates** - Only modifies files matching a known template version
- **Mode reconciliation** - An already-current `.just/lib/*.sh` without the `+x` bit gets it back (#508)
- **Cleaned debris left alone** - A `cleaned_files` entry that is still on disk is never refreshed; the sync points at `just reclean` (#509)
- **What's new** - A sync that changed files ends with the template release-note headings for the versions it moved through, plus the new files and modules (#517)
- **Local preservation** - Files with modifications are skipped and reported
- **Clear reporting** - Shows updated/skipped/new files with version info
- **Diagnostic tools** - `checksums_verify` and `checksums_diff` for preview and inspection
- **Post-cleanup audit** - `reclean` verifies a derived repo's clean_template end state (debris, stale imports, vendored attribute, SUPPORT.md links) and offers to fix what it finds - one y/N for everything by default, or one per finding with the `each` token (a declined finding is left as-is but keeps the exit code 1, because remaining debris is still debris); its debris list comes from the remote manifest's `cleaned_files` array, and `validate_cleaned_path` (common.sh, the #347 charter applied to rm authority) bounds what it will ever touch to the clean_template removal charter

The system uses five core scripts in `.just/lib/`:

- **generate_checksums.sh** - Extract checksums from git history with version tracking, and fail generation when the `CLEANED_FILES` list drifts from the files `clean_template` removes (#381)
- **checksums_preview.sh** - Print the manifest `main` will regenerate once the branch is squash-merged (throwaway worktree, PR title as the subject); `--check` compares it with the squashed tree's committed copy (exit 3 on mismatch). Template-only, used by `_checksums_autoregen` and the Checksums Verification workflow (#202)
- **tracked_file_bytes.sh** - Fail when a CHECKSUMS-tracked file (`files` and `hooks`) would be rewritten by the pre-commit `trailing-whitespace` or `end-of-file-fixer` hooks: trailing whitespace (CR included), no final newline, a blank last line, or a lone-newline file. Template-only, run by the Checksums Verification workflow and by hand (#498, #513)
- **template_update.sh** - Core update logic (compare, download, verify, rollback on failure)
- **template_sync_test.sh** - Test suite with fixtures in `.just/test/fixtures/template_sync/`

### GitHub Actions

Workflows in `.github/workflows/`:

- **markdownlint.yml** - Enforces markdown standards using `markdownlint-cli2`
- **checkov.yml** - Security scanning for GitHub Actions (continues on error, outputs SARIF)
- **actionlint.yml** - Lints GitHub Actions workflow files
- **auto-assign.yml** - Automatically assigns issues/PRs to `chicks-net`
- **claude-code-review.yml** - Claude AI review automation
- **claude.yml** - Additional Claude integration
- **cue-verify.yml** - Validates `.repo.toml` format and flags
- **pr-body-tests.yml** - Tests PR body update logic
- **template-sync.yml** - Tests template synchronization system
- **wait-for-copilot-tests.yml** - Tests the shared Copilot-wait state machine
- **codecov.yml** - Runs all test suites under kcov (`just coverage`) and uploads the merged Cobertura report to Codecov via OIDC (the GitHub App authenticates, no upload token); job needs only `id-token: write` + `contents: read`. kcov v43 is built from source, pinned to the release tag and its commit - bump `KCOV_VERSION` and `KCOV_COMMIT` together
- **checksums-verify.yml** - Checks that `.just/CHECKSUMS.json` is what `main` regenerates (on PRs through the `checksums_preview.sh` squash preview with the PR title, re-run on title edits; on `main` by regenerating directly), and that tracked files are byte-stable under pre-commit fixers through `.just/lib/tracked_file_bytes.sh` (#498, #513)
- **renovate-validate.yml** - Validates `.github/renovate.json` config
- **release.yml** - Attaches signed assets (cosign bundle, checksums, SBOM, attestations, SLSA-3 provenance) to `v*` tag releases

### Testing infrastructure

The `.just/testing.just` module provides automated testing:

- **pr_body_test** - Tests PR body update logic using `.just/lib/pr_body_test.sh`
- **template_sync_test** - Tests template sync logic using `.just/lib/template_sync_test.sh` (update-script fixtures drive `template_update.sh` and may carry a `stdin` file for the justfile import prompt and an `expected_exit` file, #500, an `env` file of variables for the run, #515, and an `expected_executable` path list, #508; recipe fixtures run the actual `just checksums_verify` / `checksums_diff` / `copilot_rollback` recipes, with an optional fixture `stdin` file for recipes that prompt; self-tests assert the harness matchers, the `common.sh` security boundary (#382), the `CLEANED_FILES` drift-guard failure modes driven through the real `generate_checksums.sh` in scratch sandboxes (#381), the squash preview against a real squash merge, and the real `_checksums_autoregen` recipe with a bare origin and a `gh` shim (#202))
- **wait_for_copilot_test** - Tests the shared Copilot-wait state machine using `.just/lib/wait_for_copilot_test.sh` (mocked `gh`/`sleep` via PATH shims)
- **cue_sync_test** - Tests cue-sync-from-github awk logic using `.just/lib/cue_sync_test.sh` (missing and commented-out keys in `[about]`)
- **repo_urls_test** - Tests `repo_urls.sh` extraction, mismatch classification, and `[urls]` repointing using `.just/lib/repo_urls_test.sh` (driven through the real cue-sync-from-github recipe in a shimmed workspace)
- **asciinema_cache_test** - Tests the `_ensure_cache_ignored` recording guard using `.just/lib/asciinema_cache_test.sh`
- **repo_toml_stub_test** - Tests repo-toml stub sandboxing and the `repo_toml_check` stub sentinel using `.just/lib/repo_toml_stub_test.sh`
- **compliance_test** - Tests the `compliance_check` OpenSSF heuristics and the VEX document check (#499) using `.just/lib/compliance_test.sh` (portable grep boundaries and media/executable classification, with patterns extracted live from `compliance.just` so recipe drift fails the suite; the VEX verdict is driven through the real `compliance_check` recipe in a scratch workspace with an offline `gh` shim - no document, tooling without a document, and a document at either accepted path, plus empty, truncated, concatenated, lone-`{}`, empty-`statements` and foreign-`@context` documents going red (#512))
- **reclean_test** - Tests the reclean audit using `.just/lib/reclean_test.sh`: `validate_cleaned_path` charter assertions plus the real `reclean` recipe driven in fixture workspaces with a local manifest (clean pass, fix-on-y, refuse-on-n, per-finding `each` mode - all-yes, selective-n, all-no, EOF-as-n - single-star upgrade, leading-slash vendored fixtures double- and single-star, duplicate-import dedupe, CRLF import strip (#516), negated vendored lines, dangling-symlink removal, symlinked-parent refusal, user-import survival, hostile-manifest and out-of-allowlist-directory refusal, template-repo informational exit, missing-manifest error, missing-SUPPORT skip, unknown-option and dash-arg-hint errors)
- **shellcheck_stamp_test** - Tests the shellcheck result stamp using `.just/lib/shellcheck_stamp_test.sh` (source assertions pin the recipe/hook wiring; library, recipe, and hook-mode cases drive the real `shellcheck_stamp.sh`, the real `shellcheck` recipe in sandbox workspaces, and the real `.githooks/pre-commit` through `core.hooksPath` commits). Runs in CI via the `coverage` workflow: `codecov.yml` invokes `just coverage`, which globs every `.just/lib/*_test.sh` on PRs that touch `.just/**` - no per-suite workflow needed
- **hooks_test** - Tests the `hooks_install` provisioning path (#493) using `.just/lib/hooks_test.sh`: the real recipe driven in scratch workspaces with curl mocked through a PATH shim (curl and sleep mocked, the curl shim answering by URL: SHA-pinned verified download with commit reminder, failed/empty/checksum-mismatched/non-script downloads, an unresolvable `main` and a hookless manifest all leaving nothing behind, the stale-hook advisory verdicts, chmod-only for a present-but-not-executable hook, and no fetch when a refusing guard fires)
- **tracked_file_bytes_test** - Tests the byte-stability guard using `.just/lib/tracked_file_bytes_test.sh`: fixtures written at runtime with `printf` (so nothing committed carries bad bytes) for clean and empty files, trailing space/tab, CRLF, no final newline, blank last line, a lone newline, a whitespace-only unterminated last line, a `hooks` entry, a missing file, usage errors, and annotation output (with workflow-command escaping) under `GITHUB_ACTIONS=true` (#513)
- **coverage_remap_test** - Tests `.just/lib/coverage_remap.sh` using `.just/lib/coverage_remap_test.sh`: kcov-shaped Cobertura inputs for pass-through, `test_update.sh` merged into `template_update.sh`, `*/.just/lib/<name>` sandbox copies, dropped out-of-scope and harness paths, a library name with a space, multi-report merging, the `--require` drift guard, the line-bound guard (a mapped line past the source's end), and a refused report landing at `OUT.rejected` (#514). The remap credits copies by line number, so the harness `sed` edits that stage modified copies must stay one line for one line
- **coverage** - Runs every `.just/lib/*_test.sh` suite under kcov and writes one Cobertura report at `.cache/coverage/cobertura.xml`, scoped to production scripts in `.just/lib/` (harnesses excluded). kcov records every `.just/lib/` and `test_update.sh` path (no leading slash: kcov matches the path bash reports, which is relative for a sandbox's `bash .just/lib/x.sh`; the output dir is absolute because a relative one loses those hits), and `.just/lib/coverage_remap.sh` merges the per-suite reports, crediting hits on sandboxed copies to the source file (the `kcov --merge` output can't be used for this: it rebuilds from kcov's binary metadata and drops copies whose temp directory is gone). `--require template_update.sh --require generate_checksums.sh` fails the recipe if those two ever show no covered lines again, a mapped line past the end of its source fails it too, and a refused report is left at `cobertura.xml.rejected`; the kcov HTML report keeps kcov's unmapped view (#514). kcov quirks handled inside the recipe: `--bash-parser` for macOS's 3.2 `/bin/bash` (bash 4.2+ required for `BASH_XTRACEFD`), `ulimit -n 1024` for the FD_SETSIZE pipe limit, and a version-stable merge path. Template-only: the codecov workflow, root `codecov.yml`, and testing.just all strip for derived repos
- **Test fixtures** - Located in `.just/test/fixtures/` (`pr_bodies/`, `template_sync/`, `wait_for_copilot/`, `cue_sync/`, `repo_urls/`, `asciinema_cache/`)

All test recipes run via GitHub Actions on every PR to ensure core functionality works.

### Markdown linting

Configuration in `.markdownlint.yml`:

- MD013 (line length) is disabled
- MD041 (first line h1) is disabled
- MD042 (no empty links) is disabled
- MD004 (list style) enforces dashes
- MD010 (tabs) ignores code blocks

Run locally: `markdownlint-cli2 **/*.md`

## Template customization

When using this template for a new project:

1. Search and replace:
    - `fini-net` → your GitHub org
    - `template-repo` → your repo name
    - `chicks-net` → your username (especially in `.github/workflows/auto-assign.yml`)
2. Update `.repo.toml` with your repository metadata
3. Run `just clean_template` to strip template documentation and files from README, repoint `.github/SUPPORT.md` issue links (#466), repoint `.repo.toml` [urls] at your repo and sync its real description/topics from GitHub, mark `.just/**` linguist-vendored in `.gitattributes`, and remove the other template-only files
4. Run `just compliance_check` to verify all community standards files are in place
5. Run `just reclean` to verify the cleanup caught everything (it finds and fixes debris an older template version left behind)

## Important implementation notes

- All git commands in `.just/gh-process.just` use standard git (no aliases required)
- The `pr` recipe runs optional pre-PR hooks if `.just/pr-hook.just` exists
- PR checks poll every 5 seconds for faster feedback, with smart startup waiting
- The `.just` directory contains modular just recipes that can be copied to other projects for updates
- just catches errors from commands when the recipe isn't a shebang form that runs another scripting engine
- just colors come from built-in constants: `{{GREEN}}`, `{{BLUE}}`, `{{RED}}`, `{{YELLOW}}`, `{{NORMAL}}`
- Hidden recipes (prefixed with `_`) are internal helpers and not shown in `just --list`
- The `again` recipe is for iterating on PRs: push, update description, watch checks
- AI agents (Claude Code, Copilot, etc.) must not run `just pr`; the user should create the PR themselves after reviewing changes

## Versioning `.just/*` changes

A version bump and release-notes entry are required whenever a **CHECKSUMS-tracked** `.just/*` file changes — i.e., any file listed in [`.just/CHECKSUMS.json`](.just/CHECKSUMS.json). That file is the single source of truth for the shipped template modules (`*.just` modules and `lib/*.sh` scripts, plus `.githooks/*` under its separate `hooks` object (#511), including `testing.just` and `clean-template.just` which `clean_template` later strips for derivative repos). Documentation, metadata, and generated files under `.just/` (`RELEASE_NOTES.md`, `README.md`, `CHECKSUMS.json` itself, generated `repo-toml.sh`, and `test/` fixtures) are **not** CHECKSUMS-tracked, so edits to them do **not** trigger a bump.

A CHECKSUMS-tracked change requires **three** coupled actions on the same branch:

1. **Bump the version.** Increment the `vX.Y` number in the `# PR create vX.Y` comment header in `.just/gh-process.just`. This comment drives the pr-creation help text, so keep the `PR create vX.Y` wording and only change the version digits. The first commit must use the `[just]` topic tag with the version token in `gh-process vX.Y` form in the first line (e.g., `🤜 [just] gh-process v7.9 add copilot_refresh hook`).
2. **Add a release-notes entry.** Add a dated entry to `.just/RELEASE_NOTES.md` describing what changed and why, mirroring the style of existing entries.
3. **Let the push regenerate CHECKSUMS in a distinct commit.** This one is automatic (#202): `_pr-hook`, which runs before every `just pr` and `just again` push, calls `_checksums_autoregen`. It previews the squash merge with `.just/lib/checksums_preview.sh` (the branch squashed onto `origin/main` in a throwaway worktree, the PR title as its subject, that tree's generator run there) and, when the manifest that would land on `main` is stale, writes the regenerated `.just/CHECKSUMS.json` and commits it on its own as `🔄 [just] regenerate CHECKSUMS for vX.Y`. Keeping the manifest update isolated from the substantive code change lets the two concerns be reviewed independently. Before previewing, the hook refuses a branch that changes a tracked file when the header is not bumped from `main` or the title's first `vX.Y` token does not match it. `just checksums_generate` still regenerates by hand from the branch's own history, but the hook's preview is what CI checks.

These three actions always go together and apply equally to every CHECKSUMS-tracked file. A change to `compliance.just` (for example) still bumps the version in `gh-process.just` and still adds a `RELEASE_NOTES.md` entry — there is a single rolling version across all `.just/*` modules, not per-module versions.

**One bump per PR.** The `vX.Y` token identifies what a PR ships, so a branch bumps the version at most once. Review-driven fixes folded into an open PR keep the same version: extend the existing `RELEASE_NOTES.md` entry in place rather than adding a new one, and `just again` regenerates the manifest (the version digits do not change). Fix commits need no version token: `generate_checksums.sh` labels each entry from the `vX.Y` in a commit subject, and the squash replaces every branch commit with one whose subject is the PR title, so the title (the first commit's message) is the only subject `main` ever reads. Edit the title on GitHub and the next `just again` (and CI, which re-runs on a title edit) previews with the new one. Start a new bump only on a later branch, after the previous version has merged.

**RELEASE_NOTES.md indentation.** Numbered-list continuation lines in `RELEASE_NOTES.md` entries must be indented by a multiple of 2 spaces (2 or 4). Never use the 3-space indent that visually aligns under the list marker — `.editorconfig` sets `indent_size = 2` for `*.md`, and editorconfig-checker fails CI on any indent that is not a multiple of 2. This has regressed three times (#289 twice, #317 once), usually when a follow-up commit appends list items. `just editorconfig_check` now guards this in `_pr-hook`, which runs before every `just pr` / `just again` push.

**Why the manifest is reproducible.** `CHECKSUMS.json` records only `checksum`, `version` and `is_latest` per entry (plus `schema_version`, `template_repo` and `cleaned_files`). It holds no commit hashes, dates or generation stamp, because a squash merge rewrites all three (#202). Regenerating on `main` therefore reproduces the committed manifest byte for byte, and the `Checksums Verification` workflow checks exactly that: on a PR through the squash preview with the PR title, on `main` by regenerating directly. A `main` failure means a rebase merge or a squash subject edited in the GitHub UI, and needs a follow-up PR that regenerates. Two open `.just` PRs both change `CHECKSUMS.json`, so whichever merges second no longer squashes cleanly (the preview exits 1 and says to rebase). Rebase on `main`, resolve a `CHECKSUMS.json` conflict by taking either side, and run `just again`: the hook regenerates the manifest from history, so the side you kept does not matter. The second PR usually also collides on the version, because both bumped from the same `main`. Bump it again to the next number, rename its `RELEASE_NOTES.md` entry to match, and retitle the PR.

**Byte stability of CHECKSUMS-tracked files.** Files listed in `CHECKSUMS.json` reach derived repos byte-for-byte, and `update_from_template` identifies each one by its exact checksum. Hooks that rewrite files at commit time (the pre-commit-hooks `trailing-whitespace` and `end-of-file-fixer` fixers are the common ones) turn a whitespace-only line or a missing or doubled final newline into bytes that match no template version, and the sync then skips that file as locally modified on every run (#498). Keep every tracked file free of trailing whitespace and ended by exactly one newline: strip whitespace-only lines to empty lines rather than deleting them. The `Checksums Verification` workflow fails on anything a fixer would rewrite.

## Dependencies

### Required tools

- `just` - Command runner for all recipes (>= 1.29.0: the positional-argument recipes use the per-recipe `[positional-arguments]` attribute, #367)
- `gh` - GitHub CLI for PR and release management
- `git` - Version control

### Optional tools

- **gum** - Interactive selection tool for `copilot_pick` recipe
  - Install: `brew install gum` (macOS) or see <https://github.com/charmbracelet/gum>
  - Usage: `just copilot_pick` (must be run from a branch with an open PR)
- **asciinema** - Terminal recorder for `pr`/`again` recipes (only when `asciinema-record = true` in `.repo.toml`)
  - Install: `brew install asciinema` (macOS) or see <https://asciinema.org>
  - Usage: set `asciinema-record = true`, then `just pr` / `just again` record into `.cache/<recipe>-<PR#>-<pid>.cast`
