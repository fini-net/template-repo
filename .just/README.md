# .just directory

Just recipe files live in this directory.

## Source of Truth

The master copy of these project files lives in the
[FINI template-repo](https://github.com/fini-net/template-repo)
and you should be able to copy them into your
project for updates.

You should read our
[release notes](https://github.com/fini-net/template-repo/blob/main/.just/RELEASE_NOTES.md)
to learn more about the history of how we have evolved the github PR process.

We use the
[repos-summary script](https://github.com/chicks-net/chicks-home/blob/main/bin/repos-summary)
to see which of our repos need updates of the just files.

## Justfile Imports

The root `justfile` is each repo's own file, and `just update_from_template`
only carries `.just/`, so a sync never decides which modules the `justfile`
imports. Each module needs a line like `import? '.just/hooks.just'`. Without
one, `just` never reads the module and its recipes are missing from
`just --list`.

When a tracked module is on disk without an import line, `just
update_from_template` lists the missing lines and asks before adding them.
That includes a module that arrived in an earlier sync without one. If you
decline, the sync exits with an error and asks again on the next sync. A
module you leave unimported on purpose is left alone when the `justfile` has
a line like `# update_from_template: skip .just/copilot.just`.

The `justfile` is found by any of the names `just` itself searches for:
`justfile`, `Justfile`, or `.justfile`.

## Writing a Sync PR

Derived repos don't keep a copy of `RELEASE_NOTES.md`, so the sync summary is
your best record of what arrived. At the end of a sync that changed something,
`just update_from_template` prints a "What's new" section. It lists the
template release-note headings for the versions the files moved through, links
to the full notes, and names the files that arrived new.

Use it for two things:

- In the sync PR body, describe the versions the diff spans and the new
  recipes and modules, not only the first commit's topic. Read the linked
  release notes for the details.
- Add new modules to any module list in the repo's own docs, such as the
  "imports N modules" list in `CLAUDE.md`. Nothing else will remind you.

## Included Just Files

### gh-process.just - Git/GitHub Workflow Automation

Core PR lifecycle management with these features:

#### Branch Management

- **Branch creation** - `just branch <name>` creates dated branches in `$USER/YYYY-MM-DD-<name>` format
- **Branch escape** - `just sync` returns to main branch and pulls latest changes
- **UTC date utility** - `just utcdate` prints UTC date in ISO format (used internally for branch names)

#### PR Creation and Updates

- **PR creation** - `just pr` creates PRs using first commit message as title, all commits in body
- **PR description updates** - `just pr_update` regenerates the Done section with current commits while preserving other sections
- **PR verification logs** - `just pr_verify` adds or appends timestamped content to a Verify section (reads from stdin)
- **Iterative workflow** - `just again` chains push, PR update, and checks monitoring for rapid iteration; since v9.6 it also runs `_pr-hook` (shellcheck, editorconfig check, permission sort) before pushing, so follow-up pushes get the same pre-flight checks as `just pr`
- **Terminal recording** - With `asciinema-record = true` in `.repo.toml` and asciinema installed, `pr` and `again` record the full flow into `.cache/<recipe>-<PR#>-<pid>.cast` (opt-in; default off). The recording path guards itself: `_ensure_cache_ignored` makes sure `.cache/` is gitignored before recording starts (appending `/.cache` to `.gitignore` when needed, since the root `.gitignore` does not ship with the template modules), and casts are treated as sensitive local artifacts — a recording can capture `gh` output, tokens, or accidentally displayed files, so review a cast before sharing it
- **Web viewing** - `just prweb` opens current PR in browser

#### PR Checks and AI Reviews

- **PR checks monitoring** - `just pr_checks` watches GitHub Actions checks with 5-second polling
- **AI integration** - Displays both GitHub Copilot and Claude Code review comments after checks complete
- **Standalone Claude review** - `just claude_review` shows Claude's latest PR comment without re-running checks

#### Merge and Release

- **PR merge** - `just merge` squash merges, deletes remote branch, returns to main, and pulls latest
- **Releases** - `just release <version>` creates GitHub releases with auto-generated notes, confirms (gum) before creating a release that would not advance past the latest, and pulls the new tag locally
- **Release monitoring** - `just release_age` checks how long ago the last release was published, warns if >60 days old

#### Safety and Automation

- **Sanity checks** - Hidden recipes (`_on_a_branch`, `_has_commits`, `_main_branch`, `_on_a_pull_request`) prevent mistakes
- **Pre-PR hooks** - Optional integration with `pr-hook.just` for project-specific automation

### compliance.just - Repository Health Checks

Custom compliance validation for GitHub community standards:

- **README.md** validation
- **LICENSE** file check
- **Code of Conduct** verification (`.github/CODE_OF_CONDUCT.md`)
- **Contributing Guide** check (`.github/CONTRIBUTING.md`)
- **Security Policy** validation (`.github/SECURITY.md`)
- **Pull Request Template** check (`.github/pull_request_template.md`)
- **Issue Templates** directory validation (`.github/ISSUE_TEMPLATE/`)
- **Repository description** check via GitHub API
- **CODEOWNERS** file validation
- **`.gitignore`** file check
- **`.gitattributes`** file verification
- **`justfile`** presence check
- **`.editorconfig`** validation
- **`editorconfig_check` recipe** - Runs editorconfig-checker over all git-tracked files (best-effort gate: warns and exits 0 when the tool or `.editorconfig` is missing; wired into the `_pr-hook` pre-PR checks)

All checks include colorized output with helpful (and sometimes sarcastic) messages.

### shellcheck.just - Bash Script Linting

Automated shellcheck validation for bash scripts in just recipes:

- **Automatic detection** - Scans all justfiles in repo (`justfile` and `.just/*.just`)
- **Script extraction** - Uses awk to extract bash scripts (looks for `#!/usr/bin/env bash` or `#!/bin/bash`)
- **Temporary file handling** - Creates temp files for each script and cleans up on exit
- **Shellcheck execution** - Runs shellcheck with `-x -P <tmpdir> -s bash` flags for thorough validation
- **Version tracking** - The lint tracks the latest shellcheck release (0.12.0+ as of v11.8) rather than a pinned version; the stamp hashes the tool version too, so a local upgrade self-invalidates it and forces a full re-lint, surfacing new checks like SC2337 (added in 0.12.0) instead of silently skipping
- **repo-toml stub sandboxing** - When `.just/repo-toml.sh` is missing and generation fails (no `cue`/`jq`), a default-flag stub is written into the run's temp dir and resolved via `--source-path`; the real path is never touched, and `repo_toml_check` refuses any legacy stub found there (#372)
- **Detailed reporting** - Shows which file and recipe each issue is in, with colorized output
- **Statistics** - Reports total scripts checked and issues found
- **Exit codes** - Returns 1 if issues found, 0 if all scripts pass
- **Result caching** - A fully-clean run writes a fingerprint of the full lint input set (justfile names + contents, every `.just/lib/*.sh` script - a deliberate superset of the ones recipes actually source, since the lint follows `source` lines with `-x` and over-hashing only costs a full lint - the resolved `.just/repo-toml.sh` and `.shellcheckrc` with explicit absent-tokens when missing, the rc files on the tool's search path outside the repo, `SHELLCHECK_OPTS`, and the shellcheck version) to `.cache/shellcheck.stamp` via `shellcheck_stamp.sh`; the next run skips with a printed note when the fingerprint matches. Identical inputs to a deterministic tool cannot produce new findings, so a skip cannot miss a failure a full run would have caught, and a failed run neither writes nor clobbers the stamp. The payload is built through a temp file, so an input that vanishes or turns unreadable mid-run produces no fingerprint at all - and a failing or silent hasher is refused the same way, since empty output never becomes a fingerprint - every uncertain path falls back to a full lint - and the recipe captures the fingerprint once before the lint starts and stamps exactly that value on success, so an edit made mid-lint cannot leave a stamp for content the run never examined
- **`shellcheck_fresh` recipe** - Busts the stamp and forces a full lint, re-stamping on success

### hooks.just - Git Hook Management

Installs the tracked pre-commit hook so shellcheck runs at commit time, with the stamp shared by the PR-time lint:

- **`hooks_install`** - Points git's `core.hooksPath` at the tracked `.githooks/` directory (no copying into `.git/hooks/`, so the hook is version-controlled with no copy drift), refuses to overwrite a different repo-local `core.hooksPath` (husky, lefthook, a user's own dir - normalizing `./.githooks` and absolute forms of the same directory), notes but leaves alone a global `core.hooksPath` (the local write only overrides it per-repo), and warns when `.git/hooks/` content will stop running (nothing is migrated; the hooks directory is resolved via `git rev-parse --git-path hooks`, so it also works in worktrees and submodules). Then routes through `_ensure_cache_ignored` so stamp writing is safe from the start
- **`hooks_uninstall`** - Unsets the repo-local `core.hooksPath` only, and only when it recognizes the value as this template's `.githooks` (same normalization as install) - a foreign repo-local setup (husky, lefthook) is left alone with a manual-removal hint, and a global-only value gets a "nothing to uninstall here" note instead of a crash. The tracked `.githooks/` files stay
- **The hook itself** (`.githooks/pre-commit`) - Runs `just shellcheck` when the commit stages changes under `justfile`, `.just/`, or `.shellcheckrc` (the pathspec mirrors the fingerprint's input set), stays silent otherwise, and fails the commit with a PATH hint when `just` is missing. The stamp a clean commit leaves behind is what lets `_pr-hook` (from `just pr` and `just again`) skip the lint instead of rerunning it
- **Index vs working tree** - The hook decides from the staged diff, but the lint always examines the working tree - with partial staging (`git add -p`) the committed content may differ from what was linted, the standard pre-commit caveat
- **Sync scope** - `.githooks/` ships with the repo checkout but lives outside the template sync system's `.just/` charter, so `just update_from_template` does not carry it into derived repos; `hooks_install` fails loudly if the shim is missing

### pr-hook.just - Pre-PR Hook Template

Optional pre-PR automation hook:

- **Called automatically** - Invoked by `just pr` if this file exists
- **Default checks** - Runs `just shellcheck`, `just editorconfig_check`, and `just claude_permissions_sort` before creating a PR
- **Stamp-aware** - The `just shellcheck` call skips with a printed note when `.cache/shellcheck.stamp` is fresh (e.g., left by the pre-commit hook), so the PR flow never reruns a lint that already passed on identical inputs; `just shellcheck_fresh` forces the full run
- **Customizable** - Replace or extend with project-specific tasks (e.g., Hugo rebuilds, asset compilation)
- **Hidden recipe** - Uses `_pr-hook` naming to indicate internal use only

### install-prerequisites.sh - Prerequisites Installation Helper

Standalone shell script that automates installation and verification of all required tools:

- **Automatic detection** - Checks for all required tools: `just`, `gh`, `shellcheck`, `markdownlint-cli2`, `jq`
- **Smart installation** - On macOS with Homebrew, automatically installs missing tools
- **Manual guidance** - On Linux, provides appropriate installation commands for apt-get, dnf, or pacman
- **Clear reporting** - Shows what's already installed vs. what's missing with color-coded output
- **Error handling** - Detects missing package managers, provides helpful error messages
- **Verification mode** - Run multiple times to verify installations completed successfully

Run `./.just/lib/install-prerequisites.sh` to check your environment or install missing tools. Makes onboarding new contributors significantly smoother.
