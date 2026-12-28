# Release Notes: `.just` modules

This file tracks changes to the shared `.just/` recipes and scripts that derived
repos pull in with `just update_from_template`. All modules share one rolling
version number, the `# PR create vX.Y` header in `gh-process.just`. Entries
focus on what changes for people running the recipes; the linked issues and PRs
carry the implementation details and review history.

## December 2026

### v13.2 - markdownlint-cli2 v0.25.0, with the version ceremony #531 skipped (2026-12-28)

- Finishes Renovate's PR [#531](https://github.com/fini-net/template-repo/pull/531),
  which merged without the version bump, release-notes entry and manifest
  update that a change to a CHECKSUMS-tracked file needs.

- **`install-prerequisites.sh` installs markdownlint-cli2 v0.25.0.** The macOS
  npm fallback is pinned to the v0.25.0 commit SHA (`f9ea9a3`), up from v0.24.1.
  Nothing else about the install changed.
- **The manifest gets a real version for the new state.** The generator labels
  each file state from the subject of the commit that made it, and #531's
  subject ends in "to v0.25.0", so regenerating would have labeled the state
  `v0.25`. This release changes the same file (the pin comment's stale
  `@0.24.1` example, plus a note on what to do when a Renovate bump merges
  as-is), so the latest entry is `v13.2`. The #531 state is still in history,
  labeled `v0.25` and never `is_latest`. No derived repo can hold it, since no
  manifest on `main` ever listed it.

### v13.1 - failed fetches say why, and the last #518 nits (2026-12-26)

- Fixes issue [#518](https://github.com/fini-net/template-repo/issues/518),
  the small items left over from the v12.0-v12.4 review sweep. Its other three
  items shipped in v12.5, v12.6 and v12.8.

- **Behavior change: a failed fetch now shows curl's reason.**
  `checksums_verify`, `checksums_diff`, `reclean` and the manifest fetch in
  `update_from_template` used to throw curl's stderr away and print only a
  generic "Failed to fetch" line. curl's one-line reason (DNS, 404, TLS) now
  comes first, the same way `hooks_install` already does it. The
  `update_from_template` manifest fetch prints it once per retry. The
  release-notes fetch at the end of a sync stays quiet, since it's only a
  nice-to-have.
- **No `/.config` fallback for the shellcheck stamp.** With both `HOME` and
  `XDG_CONFIG_HOME` unset, `shellcheck_stamp.sh` used to look for
  `/.config/shellcheckrc`. Now it skips the XDG rc, as it already did for
  `$HOME/.shellcheckrc`.
- **`reclean`'s doc comment covers two quirks of `each`.** A manifest
  literally named `each` has to be passed as `./each`. And in each-mode, file
  removals happen as you answer, while import lines are stripped together
  after the last prompt, so an interrupted run is part-way applied.
- **Renovate patterns now match (not a `.just` file).** The regex managers in
  `.github/renovate.json` had undelimited `managerFilePatterns`, which Renovate
  reads as globs, so they never matched a file. The markdownlint-cli2 pin
  reminder from v12.6 had never fired. The patterns are wrapped in `/.../`
  now, and the redundant `just-version` manager is gone, since the built-in
  GitHub Actions manager already bumps `setup-just` (#520). That manager
  names the dep `just`, so the `casey/just` entry in the release-age rule
  matched nothing and is gone too (the GitHub Actions rule already waits 3
  days). A local `renovate --dry-run=extract` now finds actionlint, pyflakes,
  and markdownlint-cli2 at its pinned digest.

### v13.0 - downstream linters stop tripping on synced files (2026-12-25)

- Fixes issues [#506](https://github.com/fini-net/template-repo/issues/506),
  [#507](https://github.com/fini-net/template-repo/issues/507) and
  [#510](https://github.com/fini-net/template-repo/issues/510). Derived repos
  that run super-linter or Semgrep over `.just/` were getting findings in files
  they can't fix locally, since the next sync overwrites them. None of the
  fixes changes what a recipe does.

- **"unparseable" is now "unparsable" everywhere (#506).** codespell flagged
  the comment in `repo_urls.sh`. The same word was also in `gh-process.just`
  comments, the template sync test suite, and one message, so all of those
  changed too.
- **Behavior change: the `copilot_rollback` warning text.** A backup file
  whose name it can't parse now gets `Warning: skipping unparsable backup
  name: ...`. Anything that greps for the old spelling needs updating.
- **Behavior change: the `release` warning text.** For consistency, a latest
  tag that isn't a version now gets `is not a parsable version` instead of
  "parseable" (codespell accepts both, but the file used both spellings; from
  the Claude review of #526).
- **`common.sh` validators share one helper (#507).** `validate_filepath` and
  `validate_cleaned_path` had the same character and `..` segment checks
  copied into both, and jscpd flagged that as a clone. Both now call
  `_reject_unsafe_path_chars_and_traversal`, so the security checks can't
  drift apart. Each validator keeps its own charter checks in the same order.
- **`template_update.sh` quotes `$RETRY_DELAY` (#510).** Both retry `sleep`
  calls are now `sleep "$RETRY_DELAY"`, which clears Semgrep's
  unquoted-expansion notes.

### v12.9 - the byte-stability guard gets a test suite, and Codecov counts sandboxed copies (2026-12-25)

- Fixes issues [#513](https://github.com/fini-net/template-repo/issues/513)
  and [#514](https://github.com/fini-net/template-repo/issues/514). Both
  changes are template-only: the new scripts and their suites join
  `cleaned_files`, so `clean_template` and `reclean` remove them from derived
  repos.

- **The byte-stability check moved into `.just/lib/tracked_file_bytes.sh`
  (#513).** The `Checksums Verification` step that fails on a tracked file a
  pre-commit fixer would rewrite was an inline loop in the workflow. It's now a
  script that takes the manifest path, so it can be tested and run by hand
  before a push (`.just/lib/tracked_file_bytes.sh .just/CHECKSUMS.json`). It
  prints `path: message` lines locally and `::error` annotations under
  Actions.
- **Behavior change: a file that is a lone newline now fails the check.**
  `end-of-file-fixer` empties such a file, but the old `tail -c 2` test could
  not tell it from a normal ending. An empty file still passes, because neither
  fixer touches it. A manifest entry that is missing from disk is now reported
  instead of crashing the loop.
- **The trailing-whitespace message says a CR counts**, so a CRLF file failing
  on every line is no longer a puzzle.
- **Annotations are escaped for workflow commands.** A `%`, CR or LF in a
  finding, and a `:` or `,` in its file path, are percent-encoded so GitHub
  shows them as written (from the Claude review of #525).
- **New `tracked_file_bytes_test.sh` suite** (`just tracked_file_bytes_test`)
  writes its fixtures at runtime with `printf`, so no committed file carries
  trailing blanks or a missing newline.
- **`just coverage` now credits sandboxed copies to their source files
  (#514).** Several suites run their subject through a copy: `test_update.sh`
  for `template_update.sh`, and scratch-repo `.just/lib/` copies for
  `generate_checksums.sh` and others. kcov recorded those hits under temp paths
  that the old include path dropped, so Codecov showed 0% patch coverage for
  scripts the suites exercise thoroughly. kcov now records every
  `.just/lib/` and `test_update.sh` path. The patterns have no leading slash,
  because kcov matches them against the path bash reports, which is relative
  for a sandbox run like `bash .just/lib/generate_checksums.sh`. The output
  directory is absolute, because with a relative one kcov drops those
  relative-path hits. The new
  `.just/lib/coverage_remap.sh` then merges the per-suite reports, sums hits per
  line onto the real file, and writes the Cobertura report Codecov receives.
  It reads the per-suite reports rather than the `kcov --merge` output, because
  the kcov merge rebuilds from its binary metadata and drops every copy whose
  temp directory is gone.
- **The overall figure goes from about 22% to about 67% locally.** Every script
  a suite drives through a sandbox moves up, not just the two the issue named:
  `template_update.sh` goes from 0% to 88% and `generate_checksums.sh` from 0%
  to 70%.
- **A drift guard keeps the 0% from coming back quietly.** The recipe passes
  `--require template_update.sh --require generate_checksums.sh`, and the
  remap fails, naming the file, when either has no covered lines after the
  mapping. The printed total now comes from the remapped report. The kcov HTML
  report still shows kcov's own view, without the credited copies.
- **The remap credits by line number, so harness copies must stay one line for
  one line.** The two `sed` edits that stage modified copies in
  `template_sync_test.sh` now say so, because `--require` catches a mapping
  that stops matching but not a skewed one. A suite that leaves no report, or
  more than one, is now named in the recipe's error instead of only counted.
  The library list reaches awk through the environment, so a file name with a
  space maps whole (all from the Claude review of #525).
- **The remap also refuses a copy that grew.** A mapped line past the end of
  its source file fails the recipe, naming the file. Whenever a guard refuses,
  the report goes to `cobertura.xml.rejected` instead of `cobertura.xml`, so
  nothing downstream can upload it (second Claude review of #525).
- **New `coverage_remap_test.sh` suite** (`just coverage_remap_test`) drives
  the remap against small kcov-shaped reports.

### v12.8 - compliance_check reads the VEX document instead of trusting the filename (2026-12-25)

- Fixes issue [#512](https://github.com/fini-net/template-repo/issues/512) and
  the `compliance_test.sh` item of
  [#518](https://github.com/fini-net/template-repo/issues/518)

- **Behavior change: a broken or stub VEX document is now red (#512).** The
  `[vex]` line used to go green for any file at `vex/openvex.json` or
  `openvex.json`, without opening it, so an empty file, a truncated download,
  or a lone `{}` all read as "VEX document found". Now the file has to parse
  as exactly one JSON value, and that value has to be an object whose
  `@context` starts with `https://openvex.dev/ns` and whose `statements` array
  is not empty. Anything else is red, naming the file and what is wrong with
  it, even when VEX tooling sits next to it. This is a minimal shape check, not
  a full spec validation; `vexctl` is still the tool for that. A repo with a
  real OpenVEX document stays green.
- **Without `jq` the document is reported unvalidated, in yellow**, the way
  the Binary-Artifacts check steps aside when `file` is missing.
- **The red line for a `vex/` directory with no document offers a way out.**
  It now ends "(or remove the directory if it is unrelated)", since any
  directory by that name counts as tooling. The workflow verdict is unchanged.
- **Tests.** `compliance_test.sh` drives the new verdicts through the real
  recipe: empty, truncated, concatenated, lone `{}`, empty `statements`, a
  foreign `@context`, and a truncated document beside `vex/` tooling. The two
  green fixtures now use a minimal valid OpenVEX document instead of `{}`. A
  comment now explains the fixture's `git add -A` (Binary-Artifacts reads
  `git ls-files`), which looked like a leftover (#518).

### v12.7 - update_from_template runs its own new copy, fixes modes, skips debris, says what changed (2026-12-25)

- Fixes issues [#515](https://github.com/fini-net/template-repo/issues/515),
  [#508](https://github.com/fini-net/template-repo/issues/508),
  [#509](https://github.com/fini-net/template-repo/issues/509),
  [#517](https://github.com/fini-net/template-repo/issues/517) and
  [#516](https://github.com/fini-net/template-repo/issues/516)

- **Behavior change: a sync that replaces `template_update.sh` hands off to
  the new copy (#515).** Bash keeps reading the old script to the end of the
  run, so until now the first sync after any change to the updater ran the
  previous version's logic, and repos learned to run the recipe twice. Now,
  once the file pass is done, the run prints its summary, says
  `running the new copy`, and runs the new `template_update.sh` once more. That
  second pass finds every file current and adds only the new logic. Its exit
  status is the sync's. A `TEMPLATE_UPDATE_HANDOFF` variable set for the second
  pass stops it from handing off again, and a first pass with a failed file
  does not hand off at all (it prints the old "run it again" note instead and
  exits 1). A new copy that fails at startup is not papered over with a
  fallback: its error is printed, the sync exits non-zero, and a rerun
  recovers.
  The first pass skips the justfile import check when it hands off, so an
  answer piped into the recipe (`echo y | just update_from_template`) is still
  waiting for the new copy's prompt.
- **The handoff starts with the updater after this one.** The sync that
  *delivers* v12.7 still runs the copy the repo already has, so it ends the way
  the v12.4 entry below describes: run `just update_from_template` once more.
  From then on one run is enough.
- **The `+x` bit is fixed on files whose content is already current (#508).**
  Only a download used to set the bit, so a `.just/lib/*.sh` that a pre-v11.5
  updater delivered as 644 stayed 644 once its content was current, and
  super-linter's `BASH_EXEC` kept failing it. An already-current
  `.just/lib/*.sh` without the bit now gets it, and the summary counts it as
  `Made executable`.
- **Cleaned-file debris is left alone (#509).** A file in the manifest's
  `cleaned_files` that is still on disk (the pre-#465 `generate_checksums.sh`,
  for one) used to be refreshed like any other file. For that script, each
  refresh turned super-linter's `EDITORCONFIG` check red downstream. Now it's
  never downloaded. The sync prints
  `removed by clean_template but still present; run 'just reclean'` and counts
  it in the summary. That is a note, not an error.
- **"What's new" at the end of a sync (#517).** Derived repos have no
  `RELEASE_NOTES.md` of their own, so a sync PR used to come with nothing but
  file names. A sync that updated files now fetches the template's release
  notes and lists the entry headings for the versions it moved through, from
  the oldest version a file was updated from to the newest, followed by a link.
  It also lists the files that arrived new and flags new modules as the ones to
  add to a `CLAUDE.md` module list. A failed fetch is a one-line note. The raw
  download address and the web link are both built from one `TEMPLATE_REPO`
  constant. A file whose `+x` bit was restored isn't listed, because no content
  changed; the summary counts it as `Made executable`.
  `.just/README.md` describes the same step for whoever writes the sync PR.
- **Import check hardening (#516).** The justfile is read once per sync
  instead of once per module. `add_justfile_imports` returns early when it has
  nothing to add and guards its array expansions, so it no longer depends on
  its one caller to stay safe on bash 3.2 under `set -u`. A CRLF justfile now
  gets CRLF import lines. New fixtures cover a path with two `/./` segments
  and CRLF justfiles, both for the import check and for `reclean`'s import
  strip.
- **Test harness:** update-script fixtures can carry an `env` file (variables
  set for the run) and an `expected_executable` file (paths that must end up
  `+x`).
- **Handoff fixtures:** besides the handoff itself, fixtures pin the loop guard,
  the deferred import prompt, and a first pass where one file fails its
  checksum next to a changed `template_update.sh`: no handoff, the "run it
  again" note, exit 1.

### v12.6 - hooks_install verifies the pre-commit hook it downloads (#511) (2026-12-25)

- Fixes issue [#511](https://github.com/fini-net/template-repo/issues/511)

- **The downloaded hook is checked before it can run.** `just hooks_install`
  used to fetch `.githooks/pre-commit` from `main`, make it executable and point
  `core.hooksPath` at it, with `curl -f` and a non-empty test as the only
  checks. Every other template download is verified against `CHECKSUMS.json`,
  and this one runs on every commit. Now the recipe resolves `main` to a
  commit SHA through the GitHub API and fetches both the manifest and the hook
  from that one commit. It refuses the hook unless it starts with `#!` and its
  sha256 is the manifest's current entry, and it prints the version, the short
  SHA and the checksum it installed. Pinning both fetches to one commit means
  the CDN's per-file caching of `main` cannot hand back a mismatched pair.
  Each refusal says what to do next: a network failure suggests a retry, while
  a manifest with no hook entry, a non-script body and a checksum mismatch
  each say why a plain retry won't help.
- **What the check proves.** It proves the hook is the one template-repo
  published at that commit. It does not make template-repo itself more
  trustworthy, and it's the same origin trust `update_from_template` already
  places in every file it writes into `.just/`. The recipe comment now says
  that plainly instead of claiming the two paths were already equivalent.
- **Downloads time out and retry.** Every fetch uses `--max-time 20` and the
  same three-attempt retry loop `template_update.sh` uses, so a hung connection
  fails instead of blocking the recipe. Only failures a retry can fix are
  retried (no response, 429, or a 5xx); a 404 or 403 fails at once. curl's own
  one-line failure reason is no longer hidden.
- **A token lifts the API rate limit.** The commit lookup goes to
  `api.github.com`, which allows 60 unauthenticated requests an hour per IP,
  and a shared CI runner can use that up. When `GH_TOKEN` or `GITHUB_TOKEN` is
  set, it's sent to the API (and only there) through a `0600` header file, so
  it never appears in the process list.
- **An existing hook gets a verdict.** When `.githooks/pre-commit` is already
  there, `hooks_install` still never overwrites it, but it now says whether the
  hook matches the current template version, an older one (named), or none
  (locally modified). A derived repo that committed a downloaded hook used to
  keep it forever without a word. The check is advisory: a network failure, or
  missing `jq`, is a one-line note and the install still succeeds. Downloading
  a missing hook now requires `jq` and `sha256sum` or `shasum`, the same tools
  `update_from_template` needs.
- **The manifest has a new `hooks` section.** `generate_checksums.sh` records
  `.githooks/*` under a top-level `hooks` object next to `files`. It's not
  listed in `files`, because `template_update.sh` rejects any path outside
  `.just/`, and older copies in derived repos would report the hook as a
  failure on every sync. `schema_version` stays `1.0`, since older readers
  ignore the new key. A hook edit now needs the version bump like any tracked
  file, and the Checksums Verification byte-stability check covers it too.
- **Renovate now watches the markdownlint-cli2 pin** (part of
  [#518](https://github.com/fini-net/template-repo/issues/518)).
  `install-prerequisites.sh` pins its npm fallback to a release tag's commit
  SHA by hand, and nothing said when to bump it. A `# renovate:` marker line
  and a regex manager in `.github/renovate.json` now let Renovate rewrite the
  tag and the SHA together. That PR touches a CHECKSUMS-tracked file, so it
  cannot merge on its own. It's the reminder, and the version ceremony gets
  finished by hand.

### v12.5 - CHECKSUMS.json maintains itself and survives the squash merge (#202) (2026-12-24)

- Fixes issue [#202](https://github.com/fini-net/template-repo/issues/202)

- **The manifest no longer records `commit`, `date` or `generated_at`.** A
  squash merge rewrites all three, so every manifest minted on a branch was
  already wrong for `main`, and the next PR's regeneration had to repoint the
  stranded hashes. Nothing ever read them: `template_update.sh`,
  `checksums_verify` and the Checksums Verification workflow match on
  `checksum`, `version`, `is_latest` and `cleaned_files` only. Each entry is now
  `checksum`, `version` and `is_latest`, and `schema_version` stays `1.0`.
  `git log --follow -- .just/<file>` still has the per-version history.
- **Regenerating on `main` reproduces the committed manifest byte for byte.**
  That makes the manifest checkable by rebuilding it, and the new template-only
  `.just/lib/checksums_preview.sh` does that before the merge: it squashes the
  branch onto `main` in a throwaway worktree, with the PR title as the subject,
  and runs that tree's generator.
- **`just pr` and `just again` keep the manifest current for you.** `_pr-hook`
  now runs `_checksums_autoregen`, which previews the squash and, when the
  manifest that would land on `main` is stale, writes the regenerated one and
  commits it on its own as `🔄 [just] regenerate CHECKSUMS for vX.Y`. There is
  no manual `just checksums_generate` step anymore, though the recipe is still
  there.
- **Only the PR title needs the version token now.** The squash erases the
  branch's own commits, so a review-fix commit without `gh-process vX.Y` no
  longer mints a blank-version entry. Before it previews, the hook refuses a
  branch that changes a tracked file when the `# PR create vX.Y` header is not
  bumped from `main`, or when the title's first `vX.Y` token does not match it.
- **The Checksums Verification workflow checks reproduction, not just the
  latest checksum.** On a PR it runs the same squash preview with the PR title
  (and runs again when the title is edited). On `main` it regenerates and
  compares, which catches a rebase merge or a squash subject edited in the
  GitHub UI. It still has only read access.
- **The generator sorts in byte order (`LC_ALL=C`).** The file order in the
  manifest used to follow the machine's locale: macOS `en_US.UTF-8` lists
  `cue_sync_test.sh` before `cue_sync.awk`, a Linux runner the reverse. The old
  workflow never noticed, but a byte-for-byte reproduction check on a Linux
  runner does, so a manifest generated on a Mac failed it.
- **Derived repos see no change.** `clean_template` removes the preview script
  with the generator, and the hook stays silent without it.
- **`just pr` titles a branch by its first commit even when that commit is
  already on `main`.** `git cherry` marks such a commit with `-`, and the title
  kept a stray `- <sha>` prefix. The new hook uses the same title extraction
  when no PR exists yet, and both now strip either marker.
- **The generator's version dedupe now explains its space padding** (part of
  [#518](https://github.com/fini-net/template-repo/issues/518)). The membership
  test pads both sides with spaces so `v1.1` cannot match inside `v1.10`. A
  comment now says so, and the dedupe self-test fails if the padding goes.

### v12.4 - update_from_template offers the justfile import a module is missing (#500) (2026-12-13)

- Fixes issue [#500](https://github.com/fini-net/template-repo/issues/500)

- **`just update_from_template` now checks the root `justfile`.** Template sync
  only carries `.just/`, and the `justfile` is each repo's own file, so a module
  that arrived in a repo that already existed came with no `import` line.
  Without one `just` never reads the module, and its recipes were missing from
  `just --list`. The sync now lists each tracked module that is on disk without
  an import line and asks before adding `import? '.just/<name>.just'` for it.
- **Why it mattered.** `hooks.just` arrived with no import line in most of the
  derived repos that already existed when it did, and `just hooks_install` could
  not be run until the line was added by hand. The sync reported "Downloaded
  (new): 1 file(s)" and nothing else.
- **A repo that missed a line on an earlier sync is asked too.** The check
  looks at what is on disk, not at what this sync downloaded.
- **The first sync after this version still runs the previous script.** A sync
  that replaces `.just/lib/template_update.sh` keeps using the copy of the
  script it started with, so the new check first runs on the next sync. The
  summary says so when that happens. A repo that already has a module with no
  import line should sync twice.
- **Nothing is written without a y.** Any other answer, including the end of
  input that a scripted run gets, leaves the `justfile` alone, prints the lines
  to add by hand, and makes the sync exit with an error, so a scripted run
  reports the missing lines. Answer y on a later sync to add them.
- **A module left unimported on purpose.** Put a line like
  `# update_from_template: skip .just/copilot.just` in the `justfile`. The sync
  then leaves that module alone and does not ask about it again.
- **The `justfile` is found by any of its three names.** `justfile`, `Justfile`
  and `.justfile`, the names `just` itself searches for.
- **What counts as already imported.** Any line that `just` accepts for the same
  file: `import` or `import?`, single or double quotes, with or without a space
  after the keyword, with a trailing comment, or with a leading `./`. A
  commented-out line does not count. `testing.just` and `clean-template.just`
  never get an import line.

### v12.3 - compliance_check verifies a VEX document (#499) (2026-12-13)

- Fixes issue [#499](https://github.com/fini-net/template-repo/issues/499)

- **`compliance_check` now looks for a VEX document.** It checks for
  `vex/openvex.json` or a root `openvex.json` and reports under a new
  `[vex]` tag. A document it finds is green, and the line names its path.
  A `vex/` directory, or a workflow that mentions `openvex` or `vexctl`,
  with no document is red: the tooling is there and nothing was
  committed. No document and no tooling is a yellow advisory.
- **Why it mattered.** A derived repo that publishes VEX had to add this
  check by editing `compliance.just` itself. The edited file matched no
  template version, so `update_from_template` skipped it on every sync
  and the repo stopped getting updates to that file. gh-observer hit this
  in [gh-observer#241](https://github.com/fini-net/gh-observer/pull/241).
  The check now arrives with the template.
- **A repo with no VEX tooling is not failing.** The check comes from
  OSPS Baseline VM-04.02, which the OpenSSF Best Practices badge carries
  and which allows N/A. It is not a Scorecard check, which is why the line
  is tagged `[vex]` rather than `[openssf]`.
- **`compliance_test` covers the new check.** It exercises the workflow
  pattern and runs the real `compliance_check` recipe in a scratch
  workspace for each verdict, since template-repo itself only exercises
  the no-VEX one.
- **For derived repos.** After syncing, `just compliance_check` prints
  one new `[vex]` line. A repo that keeps its own copy of this check can
  drop it.

### v12.2 - copilot.just drops trailing whitespace that froze template sync in derived repos (#498) (2026-12-13)

- Fixes issue [#498](https://github.com/fini-net/template-repo/issues/498)

- **`copilot_pick` and `copilot_rollback` no longer ship whitespace-only
  lines.** The 13 "blank" lines that carried indentation spaces are now
  actually empty, and nothing else in `copilot.just` changed. Recipe
  behavior is identical.
- **Why it mattered.** A derived repo running the pre-commit-hooks
  `trailing-whitespace` fixer had those lines stripped the first time it
  committed the file. The result matched no template version, so
  `update_from_template` reported "has local modifications, skipping" for
  `copilot.just` on every later sync, with nothing to say it was not a
  deliberate edit. No other tracked file carried trailing whitespace.
- **A repo whose hook already stripped these lines self-heals.** The
  stripped bytes of the v11.8 `copilot.just` are exactly the v12.2 bytes, so
  the next sync reports "already at latest". A repo frozen on an older
  stripped copy still needs the one-time fix: restore the file to a known
  template version, then run `just update_from_template` again.
- **Template CI now rejects files a fixer would rewrite.** The Checksums
  Verification workflow fails when a CHECKSUMS-tracked file has a line that
  ends in whitespace, no newline at the end of the file, or a blank line at
  the end of the file (`end-of-file-fixer` rewrites the last two the same
  way). Test fixtures are not tracked, so fixtures that need trailing
  blanks are untouched.
- **For derived repos.** The template's files are now byte-stable, so the
  fixers have nothing to change in `.just/`. Excluding `.just/` from hooks
  that rewrite files is still a cheap way to protect files you customized on
  purpose.

### v12.1 - manifest dedupes same-version entries; hooks_install downloads a missing hook (#493) (2026-12-11)

- Fixes issue [#493](https://github.com/fini-net/template-repo/issues/493)
- **Related PR:** [#496](https://github.com/fini-net/template-repo/pull/496)

- **`just hooks_install` works in derived repos (#493).** Template sync only
  carries `.just/`, so derived repos never got `.githooks/pre-commit`, and the
  recipe told you to re-checkout the repo, which couldn't help. It now downloads
  the hook from template-repo main when it's missing, installs it only if the
  download is complete, and reminds you to `git add .githooks/pre-commit`. An
  existing hook is never overwritten (just made executable if needed), and
  nothing is downloaded when the recipe is about to refuse because of a foreign
  `core.hooksPath`.
- **`CHECKSUMS.json` keeps one entry per version per file.** Review-fix commits
  that reuse a PR's version token used to mint duplicate entries; the generator
  now keeps only each version's final state. What `update_from_template`
  delivers is unchanged.

### v12.0 - reclean prompts per finding; leading-slash vendored patterns (#492) (2026-12-11)

- Fixes issue [#492](https://github.com/fini-net/template-repo/issues/492)
- **Related PR:** [#494](https://github.com/fini-net/template-repo/pull/494)

- **`just reclean each` asks one y/N per finding.** The default is still a
  single all-or-nothing prompt. With `each`, you're asked about every file,
  stale import line, vendored attribute, and SUPPORT.md repoint separately, so
  you can keep something the fork re-added on purpose (say, its own
  `codecov.yml`). Declined findings still count as debris, so the exit code
  stays 1 until they're gone. EOF counts as "no", and an unrecognized argument
  is an error instead of being silently ignored.
- **`/.just/** linguist-vendored` counts as vendored (#492).** `reclean` and
  `clean_template` didn't recognize the leading-slash spelling, reported the
  attribute as missing, and a fix appended a redundant duplicate line.

### v11.9 - clean_template hardening: reclean audit, generator removal, SUPPORT.md repoint (2026-12-07)

- Fixes issues [#465](https://github.com/fini-net/template-repo/issues/465) and [#466](https://github.com/fini-net/template-repo/issues/466)
- **Related PR:** [#489](https://github.com/fini-net/template-repo/pull/489)

- **New `just reclean`** audits a derived repo for anything `clean_template`
  should have removed or fixed, including debris from forks made before this
  version: leftover template-only files (from the remote manifest's
  `cleaned_files` list), stale `import` lines in `justfile`, a missing `.just/**
  linguist-vendored` line, and SUPPORT.md links still pointing at template-repo.
  It offers to fix everything with one y/N and exits 1 while any debris remains,
  so it works as a CI check. Deletion is limited to paths `clean_template`
  itself removes, your own imports and comments are left alone, and it refuses
  to run in template-repo.
- **`clean_template` repoints `.github/SUPPORT.md` (#466)** at your repo's issue
  tracker instead of template-repo's. Only the template's own URLs are
  rewritten; your prose and other links survive.
- **`clean_template` marks `.just/**` as `linguist-vendored`** in
  `.gitattributes`, so GitHub's language bar stops showing a "Just" slice in
  derived repos. It has to be `**`: a single `*` doesn't reach `.just/lib/`.
- **`clean_template` removes `generate_checksums.sh` (#465).** It only works
  against template-repo's git history; in a derived repo it produced a bogus
  `CHECKSUMS.json`. `checksums_generate` now exits with an informational message
  when the script is absent.

### v11.8 - SC2337: `grep -q` no longer fed by pipes (2026-12-07)

- **Related PR:** [#488](https://github.com/fini-net/template-repo/pull/488)

- Fixed the race shellcheck 0.12.0 flags as
  [SC2337](https://www.shellcheck.net/wiki/SC2337): under `pipefail`, a pipeline
  ending in `grep -q` can report failure even when grep matched. The most
  exposed spot was the `asciinema rec --help` probe in `pr`/`again`, where a
  miss could quietly disable recording. All five recipe sites and
  `install-prerequisites.sh` now match without a pipe; nothing else changes.
- The recipe lint tracks the latest shellcheck (0.12.0+). Upgrading shellcheck
  automatically forces a full re-lint.

### v11.7 - pre-commit shellcheck hook with a fingerprint stamp so the PR-time lint never reruns (2026-12-02)

- **Related PR:** [#483](https://github.com/fini-net/template-repo/pull/483)

- **New `just hooks_install` / `just hooks_uninstall`.** Install points
  `core.hooksPath` at the tracked `.githooks/` directory, so the pre-commit hook
  runs `just shellcheck` whenever a commit touches `justfile`, `.just/`, or
  `.shellcheckrc`. Other commits skip it, `--no-verify` is the escape hatch, and
  a missing `just` on PATH fails the commit with a hint.
- Install refuses to clobber another repo-local hooks setup (husky, lefthook,
  etc.), notes a global `core.hooksPath` without touching it, and warns that
  scripts in `.git/hooks/` will stop running. Uninstall only removes a setting
  it recognizes as its own.
- **`just shellcheck` caches clean results.** A clean run stamps
  `.cache/shellcheck.stamp` with a fingerprint of everything that can affect the
  lint (justfiles, `.just/lib/*.sh`, `.shellcheckrc` files, `SHELLCHECK_OPTS`,
  the shellcheck version), and the next run skips when nothing changed. The hook
  and the `just pr`/`just again` lint now share work instead of repeating it.
  `just shellcheck_fresh` forces a full run. Failed runs never stamp, and
  nothing is stamped unless `.cache/` is gitignored.
- Caveats: with partial staging (`git add -p`) the hook lints the working tree,
  not exactly what you commit; and `update_from_template` doesn't carry
  `.githooks/` (fixed in v12.1).
- Tip for recipe authors: a comment line in a recipe body that starts with the
  word `shellcheck` is parsed as a directive and fails the lint with SC1073.

## November 2026

### v11.6 - `just coverage`: kcov recipe, Codecov OIDC upload, template-only cleanup integration (2026-11-28)

- **Related PR:** [#476](https://github.com/fini-net/template-repo/pull/476)

- **New `just coverage`** runs every `.just/lib/*_test.sh` suite under kcov and
  writes one merged Cobertura report to `.cache/coverage/cobertura.xml`. It
  needs kcov and bash 4.2+ on PATH (on macOS, `brew install bash`), and a
  failing suite fails the recipe.
- CI uploads the report to Codecov via OIDC, so there's no upload token to store
  or rotate.
- Template-only: the recipe, `.github/workflows/codecov.yml`, and root
  `codecov.yml` are all removed by `clean_template`.

### v11.5 - BASH_EXEC green in derived repos: common.sh ships executable, syncs stop stripping the bit (2026-11-14)

- Fixes issue [#449](https://github.com/fini-net/template-repo/issues/449)
- **Related PR:** [#463](https://github.com/fini-net/template-repo/pull/463)

`common.sh` now ships executable, and `update_from_template` no longer skips the
`chmod +x` when it downloads it. This stops super-linter v9's `BASH_EXEC` check
from failing sync PRs that touch `common.sh`. No behavior change: nothing
executes `common.sh` directly.

### v11.4 - scorecard Pinned-Dependencies 10/10: pinned npm fallback, actionlint download+verify in one step (2026-11-14)

- Fixes issue [#447](https://github.com/fini-net/template-repo/issues/447)
- **Related PR:** [#462](https://github.com/fini-net/template-repo/pull/462)

- `install-prerequisites.sh`'s npm fallback for markdownlint-cli2 (used when
  brew fails) installs from a commit-pinned git URL, the only form Scorecard
  counts as pinned.
- The template's actionlint workflow now downloads and checksum-verifies the
  release tarball in one step instead of piping a script to bash.
  `actionlint.yml` isn't synced, so derived repos have to copy that change by
  hand.

### v11.3 - clean_template removes fork-time debris: CHECKSUMS.json, RELEASE_NOTES.md (2026-11-14)

- Fixes issue [#448](https://github.com/fini-net/template-repo/issues/448)
- **Related PR:** [#461](https://github.com/fini-net/template-repo/pull/461)

`clean_template` now removes `.just/CHECKSUMS.json` and `.just/RELEASE_NOTES.md`
(#448). Derived repos never read either one (sync always fetches the remote
manifest), and both were frozen snapshots of template history.
`update_from_template` never brings them back.

### v11.2 - shellcheck clean across .just/lib: glob dedupe match, mktemp exit propagation, fixture-pin drift guard (2026-11-04)

- **Related PR:** [#443](https://github.com/fini-net/template-repo/pull/443)

`shellcheck .just/lib/*.sh` now runs clean. The one real fix:
`template_update.sh` no longer ignores a failed `mktemp` (SC2155). The rest is
idiom cleanup and documented `SC2016` disables, with no behavior change.

### v11.1 - homebrew-chicks #120 review follow-ups: single-quoted shellcheck trap, || true intent (2026-11-04)

- **Review:** [homebrew-chicks
  #120](https://github.com/chicks-net/homebrew-chicks/pull/120)
- **Related PR:** [#442](https://github.com/fini-net/template-repo/pull/442)

- The `shellcheck` recipe's cleanup trap expands the temp path when it fires, so
  a `TMPDIR` containing a space no longer leaves temp files behind.
- `checksums_generate` refuses to run while the `# PR create vX.Y` header in
  `gh-process.just` disagrees with the newest release-notes entry (template-repo
  only).

### v11.0 - release version-order confirmation (#436) (2026-11-02)

- Fixes issue [#436](https://github.com/fini-net/template-repo/issues/436)
- **Related PR:** [#439](https://github.com/fini-net/template-repo/pull/439)

- **`just release` asks before going backwards.** GitHub's "Latest" badge
  follows the newest *created* release, not the highest version, so tagging
  `v1.0.0` after `v1.2.0` makes the old version Latest. When the new version
  doesn't strictly advance past the current latest release (semver ordering, so
  `-rc1` sorts before the final release), the recipe asks for confirmation via
  gum. Declining cancels cleanly with exit 0. This is a major bump because a
  recipe that used to run unattended can now prompt.
- The check is skipped with a warning when there are no releases yet, the latest
  tag isn't semver, or `gh` fails.
- There's no non-interactive override for automated backports yet.

### v10.9 - cleaned_files drift guard + not-locally-verifiable note (2026-11-02)

- Fixes issue [#381](https://github.com/fini-net/template-repo/issues/381)
- **Related PR:** [#438](https://github.com/fini-net/template-repo/pull/438)

`checksums_generate` fails when its `CLEANED_FILES` list drifts from what
`clean_template` actually removes (template-repo only; derived repos get a note
instead). It immediately caught `docs/template-repo-banner.png` missing from the
list.

### v10.8 - release accepts semver pre-release/build tags (2026-11-02)

- Fixes issue [#379](https://github.com/fini-net/template-repo/issues/379)
- **Related PR:** [#437](https://github.com/fini-net/template-repo/pull/437)

`just release` accepts semver pre-release and build tags again (`v1.0.0-rc1`,
`v1.0.0+build.5`), which v9.7's injection hardening had rejected. Pre-release
tags publish with `--prerelease` so they don't grab the Latest badge. The
injection guard is as strict as before.

### v10.7 - copilot_rollback dotglob reset + security-boundary test coverage (2026-11-02)

- Fixes issues [#378](https://github.com/fini-net/template-repo/issues/378) and
  [#382](https://github.com/fini-net/template-repo/issues/382)
- **Related PR:** [#434](https://github.com/fini-net/template-repo/pull/434)

`copilot_rollback` turns `dotglob` back off after listing backups. The sync
system's path validation and `copilot_rollback` also gained end-to-end tests.

### v10.6 - template_sync_test: mismatch dump + DRY matcher/state helpers (2026-11-02)

- Fixes issues [#376](https://github.com/fini-net/template-repo/issues/376) and
  [#377](https://github.com/fini-net/template-repo/issues/377)
- **Related PR:** [#433](https://github.com/fini-net/template-repo/pull/433)

Test harness only: a failing `template_sync_test` fixture now prints expected vs
actual output and names the offending file. No recipe changes.

### v10.5 - compliance suite: enforced terminal-token extraction guard (2026-11-02)

- **Related PR:** [#432](https://github.com/fini-net/template-repo/pull/432)

Test harness only: `compliance_test.sh` fails loudly if a pattern extraction
gets truncated. No recipe changes.

### v10.4 - compliance review follow-ups: single-quote constraint, missing-tool reporting (2026-11-02)

- **Related PR:** [#431](https://github.com/fini-net/template-repo/pull/431)

`compliance_check` reports every missing tool instead of only the last one it
checked.

### v10.3 - compliance: binary-artifact split, portable grep, SUPPORT.md (2026-11-02)

- Fixes issues [#373](https://github.com/fini-net/template-repo/issues/373),
  [#380](https://github.com/fini-net/template-repo/issues/380), and
  [#386](https://github.com/fini-net/template-repo/issues/386)
- **Related PR:** [#430](https://github.com/fini-net/template-repo/pull/430)

- **`compliance_check` stops flagging images and PDFs as binary artifacts
  (#373).** Executables stay red; media files and blobs over 1MB get yellow
  advisories; favicons count as media. Files are classified by content, not
  name.
- The OpenSSF checks work with macOS's BSD grep (#380). Before, some matches
  failed silently.
- `compliance_check` verifies `.github/SUPPORT.md` exists (#386).

### v10.2 - repo-toml stub sandboxing, repo_toml_check stub sentinel (2026-11-01)

- Fixes issue [#372](https://github.com/fini-net/template-repo/issues/372)
- **Related PR:** [#428](https://github.com/fini-net/template-repo/pull/428)

`just shellcheck` no longer writes its fallback stub (used when `cue` or `jq` is
missing) to the real `.just/repo-toml.sh`, where it looked fresh and quietly fed
default values to `pr`, `again`, `release`, and friends. `repo_toml_check` flags
a leftover stub from v10.1; deleting it is all the cleanup you need.

### v10.1 - asciinema .cache gitignore guard, sensitive-recording caveat, single-guard pr (2026-11-01)

- Fixes issues [#374](https://github.com/fini-net/template-repo/issues/374) and
  [#375](https://github.com/fini-net/template-repo/issues/375)
- **Related PR:** [#427](https://github.com/fini-net/template-repo/pull/427)

- Before recording, `pr` and `again` make sure `.cache/` is gitignored
  (appending `/.cache` to `.gitignore` if needed), so `git add -A` can't sweep a
  `.cast` file into a commit. Recordings can capture tokens or `gh` output, so
  review them before sharing.
- `pr` no longer runs its `_has_commits` check twice.

### v10.0 - clean_template repoints .repo.toml URLs; cue sync refuses stale URLs (2026-10-31)

- Fixes issue [#420](https://github.com/fini-net/template-repo/issues/420)
- **Related PR:** [#426](https://github.com/fini-net/template-repo/pull/426)

- **`clean_template` repoints `.repo.toml` `[urls]`** at your repo (from the
  origin remote) and syncs its real description and topics. Before this, derived
  repos kept template-repo's URLs, so `cue-sync-from-github` kept importing the
  template's metadata and `cue-verify` passed anyway.
- `cue-sync-from-github` refuses to write when `web_url` doesn't match the git
  origin. `cue-verify` fails on a repo-name mismatch and warns on an org-only
  mismatch (normal for a contributor's fork).
- `clean_template` works from any directory, and README badges work with HTTPS
  remotes.

## September 2026

### v9.9 - self-contained positional-argument recipes + bare-justfile test pass (2026-09-14)

- Fixes issues [#367](https://github.com/fini-net/template-repo/issues/367) and
  [#368](https://github.com/fini-net/template-repo/issues/368)
- **Related PR:** [#369](https://github.com/fini-net/template-repo/pull/369)

**Fixes `claude`, `branch`, `release`, and `checksums_diff` in derived repos,**
broken by v9.7. They depended on `set positional-arguments` in the root
justfile, which derived repos don't have, so arguments were dropped or failed
with `$1: unbound variable`. They now use the per-recipe
`[positional-arguments]` attribute, which **requires just >= 1.29.0**. The tests
now run against a bare derived-repo justfile so this can't sneak through again.

### v9.8 - claude_review is the single print site for the Copilot summary line (2026-09-13)

- **Related PR:** [#363](https://github.com/fini-net/template-repo/pull/363)

The "No unresolved Copilot suggestions" line prints once per `just pr` / `just
again` run instead of twice.

### v9.7 - injection hardening: positional args for branch/release/claude (2026-09-12)

- Fixes issues [#353](https://github.com/fini-net/template-repo/issues/353) and
  [#359](https://github.com/fini-net/template-repo/issues/359)
- **Related PR:** [#362](https://github.com/fini-net/template-repo/pull/362)

- `branch`, `release`, and `claude` no longer paste their arguments into the
  recipe with `{{...}}`, which was command-injectable. They use positional
  arguments instead.
- `release` requires a strict `vX[.Y[.Z]]` version (loosened for pre-release
  tags in v10.8).
- This broke derived repos without a root-level `set positional-arguments`;
  fixed in v9.9.

### v9.6 - release-process hygiene: editorconfig pre-push guard (2026-09-12)

- Fixes issue [#329](https://github.com/fini-net/template-repo/issues/329)
- **Related PR:** [#361](https://github.com/fini-net/template-repo/pull/361)

New `editorconfig_check` recipe runs in `_pr-hook`, so `just pr` and `just
again` catch editorconfig failures before pushing instead of in CI. A missing
`editorconfig-checker` only warns, and `install-prerequisites.sh` knows how to
install it.

### v9.5 - test infrastructure: wait_for_copilot suite + recipe-gate coverage (2026-09-11)

- Fixes issues [#330](https://github.com/fini-net/template-repo/issues/330) and
  [#354](https://github.com/fini-net/template-repo/issues/354)
- **Related PR:** [#360](https://github.com/fini-net/template-repo/pull/360)

Test-only: the Copilot-wait loop and the `checksums_verify` / `checksums_diff`
recipes have automated tests now. No recipe changes.

### v9.4 - misleading comment fixes (2026-09-11)

- Fixes issues [#339](https://github.com/fini-net/template-repo/issues/339) and
  [#337](https://github.com/fini-net/template-repo/issues/337)
- **Related PR:** [#357](https://github.com/fini-net/template-repo/pull/357)

Comment-only fixes. A new Copilot instructions file,
`.github/instructions/review-guidance.instructions.md`, stops Copilot from
flagging the `unset` idiom in `update_pr_body.sh`. Template sync only ships
`.just/`, so copy it into derived repos by hand if you want it.

### v9.3 - install-prerequisites.sh cleanup (2026-09-10)

- Fixes issues [#335](https://github.com/fini-net/template-repo/issues/335) and
  [#333](https://github.com/fini-net/template-repo/issues/333)
- **Related PR:** [#356](https://github.com/fini-net/template-repo/pull/356)

`install-prerequisites.sh` falls back to npm when a Homebrew install of
markdownlint-cli2 fails, and the unsupported-OS hint suggests npm instead of a
dead-end `brew install`.

### v9.2 - check recipes fail gracefully and report accurately (2026-09-10)

- Fixes issues [#340](https://github.com/fini-net/template-repo/issues/340),
  [#328](https://github.com/fini-net/template-repo/issues/328), and
  [#334](https://github.com/fini-net/template-repo/issues/334)
- **Related PR:** [#355](https://github.com/fini-net/template-repo/pull/355)

- `compliance_check` skips the repo-description check with a yellow note when
  `gh` fails, instead of aborting or reporting a false problem (#340).
- The Token-Permissions check only counts top-level `permissions:` blocks, so
  job-level blocks no longer produce a false pass (#328).
- `just shellcheck` writes a stub instead of failing when `.just/repo-toml.sh`
  can't be generated (#334; refined in v10.2).

### v9.1 - template-sync security and correctness (2026-09-10)

- Fixes issues [#347](https://github.com/fini-net/template-repo/issues/347),
  [#348](https://github.com/fini-net/template-repo/issues/348),
  [#346](https://github.com/fini-net/template-repo/issues/346),
  [#336](https://github.com/fini-net/template-repo/issues/336), and
  [#338](https://github.com/fini-net/template-repo/issues/338)
- **Related PR:** [#352](https://github.com/fini-net/template-repo/pull/352)

- **Security:** `update_from_template` validates every path in the remote
  manifest (must be under `.just/`; no `..`, quotes, backslashes, or control
  characters) and skips bad entries with exit 1. `checksums_verify` and
  `checksums_diff` use `mktemp` instead of predictable `/tmp` names.
- `template_sync_test` exits with a friendly message in derived repos instead of
  failing.
- Checksum mismatches print expected vs actual.

### v9.0 - asciinema recording of pr/again behind asciinema-record flag (2026-09-05)

- Fixes issue [#324](https://github.com/fini-net/template-repo/issues/324)
- **Related PR:** [#345](https://github.com/fini-net/template-repo/pull/345)

`just pr` and `just again` can record the whole run with asciinema into
`.cache/<recipe>-<PR#>-<pid>.cast`. It's opt-in via `asciinema-record = true` in
`.repo.toml` (default off). Casts capture raw terminal output with no secret
filtering, so review them before sharing. Works with asciinema 2.x and 3.x, and
the recipes still return the real exit code.

### v8.9 - fix copilot_rollback parsing for legacy backups (2026-09-05)

- Fixes issue [#332](https://github.com/fini-net/template-repo/issues/332)
- **Related PR:** [#344](https://github.com/fini-net/template-repo/pull/344)

`copilot_rollback` now lists backups of dotfiles (which means everything under
`.just/`, previously invisible) and correctly decodes legacy backup names. One
limit can't be fixed: a legacy backup of a file with `_` in its name decodes
that `_` as `/`.

### v8.8 - guard `set -e` bare commands and jq-derived integer comparisons (2026-09-05)

- Fixes issues [#326](https://github.com/fini-net/template-repo/issues/326) and
  [#327](https://github.com/fini-net/template-repo/issues/327)
- **Related PR:** [#341](https://github.com/fini-net/template-repo/pull/341)

`copilot_pick`, `copilot_refresh`, and `_wait_for_checks` show their fallback
messages on a transient `gh` failure instead of aborting, and an empty count no
longer crashes with "integer expression expected".

## August 2026

### v8.7 - pr_checks skips redundant Copilot wait on gh observer path (2026-09-01)

- Fixes issue [#320](https://github.com/fini-net/template-repo/issues/320)
- **Related PR:** [#322](https://github.com/fini-net/template-repo/pull/322)

`pr_checks` skips its own Copilot wait when `gh observer` already waited for
Copilot, saving up to ~3 minutes per run.

### v8.6 - compliance_check verifies a custom social preview image (2026-09-01)

- Fixes issue [#242](https://github.com/fini-net/template-repo/issues/242)
- **Related PR:** [#321](https://github.com/fini-net/template-repo/pull/321)

`compliance_check` verifies a custom social preview image is uploaded
(Settings > General > Social preview). This repo failed the check the day it
landed, which is a decent sign it works.

### v8.5 - compliance_check gains OpenSSF Scorecard-aligned checks (2026-08-28)

- Fixes issue [#314](https://github.com/fini-net/template-repo/issues/314)
- **Related PR:** [#317](https://github.com/fini-net/template-repo/pull/317)

`compliance_check` gains eleven report-only OpenSSF Scorecard checks using only
`git`, `gh`, and `grep`: Binary-Artifacts, CI-Tests, Code-Review,
Dangerous-Workflow, Dependency-Update-Tool, Maintained, Pinned-Dependencies,
Packaging, SAST, Signed-Releases, and Token-Permissions.

### v8.4 - pr_checks waits for Copilot; shared poll script; claude_review cleanup (2026-08-14)

- Fixes issue [#299](https://github.com/fini-net/template-repo/issues/299)
- **Related PR:** [#300](https://github.com/fini-net/template-repo/pull/300)

`pr_checks` waits for Copilot's review of the PR's current HEAD before
reporting, so it no longer prints "looks good!" before Copilot has weighed in. A
stale review gets a warning pointing at `copilot_refresh`, and `claude_review`
always prints the Copilot summary.

### v8.3 - copilot_refresh detects in-progress and zero-comment reviews (2026-08-04)

- Fixes issue [#288](https://github.com/fini-net/template-repo/issues/288)
- **Related PR:** [#289](https://github.com/fini-net/template-repo/pull/289)

`copilot_refresh` recognizes in-progress reviews, treats a zero-comment review
as done instead of timing out, and finds Copilot's review even when someone else
reviewed after it.

## June 2026 - Bug squash June

### v8.2 - document unset single-quote idiom (2026-06-29)

- Fixes issue [#203](https://github.com/fini-net/template-repo/issues/203)
- **Related PR:** [#222](https://github.com/fini-net/template-repo/pull/222)

Comment-only: explains the single-quoted `unset` idiom in `update_pr_body.sh` so
reviewers stop flagging it.

### v8.1 - fix awk backslash mangling in cue-sync (2026-06-29)

- Fixes issue [#198](https://github.com/fini-net/template-repo/issues/198)
- **Related PR:** [#221](https://github.com/fini-net/template-repo/pull/221)

`cue-sync-from-github` handles backslashes in the GitHub description. Before,
they were mangled and sync failed every time for that repo.

### v8.0 - extract shared `cue_sync.awk` (2026-06-29)

- Fixes issue [#196](https://github.com/fini-net/template-repo/issues/196)
- **Related PR:** [#219](https://github.com/fini-net/template-repo/pull/219)

The `cue-sync-from-github` awk program moved into `.just/lib/cue_sync.awk`,
shared by the recipe and its tests and synced to derived repos. No behavior
change.

### v7.9 - fix `copilot_rollback` restoring to wrong path (2026-06-29)

- Fixes issue [#199](https://github.com/fini-net/template-repo/issues/199)
- **Related PR:** [#216](https://github.com/fini-net/template-repo/pull/216)

`copilot_rollback` restores to the right path instead of silently writing
somewhere that doesn't exist. See v8.9 for legacy backup names.

### Docs - clarify `.just/*` versioning rule and emoji wording in CLAUDE.md (2026-06-28)

- **Related PR:** [#215](https://github.com/fini-net/template-repo/pull/215)

No recipe changes. The versioning rule now lives in one [Versioning `.just/*`
changes](../CLAUDE.md#versioning-just-changes) section of CLAUDE.md.

### v7.8 - fail on malformed web_url in repo_toml_generate (2026-06-28)

- Fixes issue [#200](https://github.com/fini-net/template-repo/issues/200)
- **Related PR:** [#214](https://github.com/fini-net/template-repo/pull/214)

`repo_toml_generate` fails on a malformed `web_url` instead of producing garbage
org and repo names.

### v7.7 - fix errexit bypass in cue-sync-from-github (2026-06-28)

- **Related issue:**
  [#197](https://github.com/fini-net/template-repo/issues/197)
- **Related PR:** [#213](https://github.com/fini-net/template-repo/pull/213)

`cue-sync-from-github` stops when awk fails instead of carrying on with a stale
`.repo.toml`.

### v7.6 - guard gh-observer detection when gh absent (2026-06-28)

- **Related issue:**
  [#201](https://github.com/fini-net/template-repo/issues/201)
- **Related PR:** [#212](https://github.com/fini-net/template-repo/pull/212)

`install-prerequisites.sh` lists `gh-observer` as missing when `gh` itself isn't
installed, instead of erroring.

### v7.5 - skip workflow watcher in pr_checks when repo has no workflows (2026-06-28)

- **Related issue:**
  [#182](https://github.com/fini-net/template-repo/issues/182)
- **Related PR:** [#211](https://github.com/fini-net/template-repo/pull/211)

`pr_checks` skips the workflow watcher in repos with no `.github/workflows`
directory.

### v7.4 - fix is_cleaned jq filter in checksums_verify (2026-06-26)

- **Related issue:**
  [#195](https://github.com/fini-net/template-repo/issues/195)
- **Related PR:** [#208](https://github.com/fini-net/template-repo/pull/208)

`checksums_verify` no longer reports every missing file as "removed by
clean_template".

### v7.3 - shellcheck auto-generates repo-toml.sh (2026-06-26)

- **Related issue:**
  [#192](https://github.com/fini-net/template-repo/issues/192)
- **Related PR:** [#207](https://github.com/fini-net/template-repo/pull/207)

`just shellcheck` generates `.just/repo-toml.sh` on a fresh clone instead of
failing with confusing SC1091 "Not following" errors.

### v7.2 - clean_template strips cue-sync test infra; mktemp portability (2026-06-26)

- **Related issue:**
  [#194](https://github.com/fini-net/template-repo/issues/194)
- **Related PR:** [#205](https://github.com/fini-net/template-repo/pull/205)

`clean_template` removes the cue-sync test runner and its workflows, which were
dead weight (and in one case failing) in derived repos. `mktemp -d` works on
macOS.

### v7.1 - Drop npm fallback for markdownlint-cli2 (2026-06-25)

- Fixes issue [#185](https://github.com/fini-net/template-repo/issues/185)
- **Related PR:** [#186](https://github.com/fini-net/template-repo/pull/186)

`install-prerequisites.sh` on macOS is brew-only; the unpinned npm fallback hurt
the Scorecard Pinned-Dependencies score. (A pinned fallback returned in v11.4.)

### v7.0 - Resolve v6.9/v6.10 version-label confusion (2026-06-24)

- **Related PR:** [#178](https://github.com/fini-net/template-repo/pull/178)

Bookkeeping only: there was never a v6.10. Its notes folded into v6.9 and the
manifest now points at commits that actually shipped.

### v6.9 - Handle commented/missing topics & defer backup deletion (2026-06-24)

- Fixes issue [#165](https://github.com/fini-net/template-repo/issues/165)
- **Related PR:** [#175](https://github.com/fini-net/template-repo/pull/175)

`cue-sync-from-github` syncs `topics` and `description` even when the line in
`.repo.toml` is commented out or missing. Before, it skipped them and still said
"Successfully synced". The backup is now kept until verification passes and
restored on failure.

### v6.8 - Trailing blank line accumulation fix (2026-06-23)

- Fixes issue [#173](https://github.com/fini-net/template-repo/issues/173)
- **Related PR:** [#174](https://github.com/fini-net/template-repo/pull/174)

`pr_update` no longer adds a couple of trailing blank lines to the PR
description on every run.

### v6.7 - Fix update_from_template failures on test fixtures (2026-06-20)

- Fixes issue [#162](https://github.com/fini-net/template-repo/issues/162)
- **Related PR:** [#163](https://github.com/fini-net/template-repo/pull/163)

`update_from_template` no longer fails trying to download test fixtures, and it
creates target directories as needed.

## May 2026 - The Repolish Updates

### v6.6 - Cleaner Copilot Review Feedback (2026-05-22)

- Fixes issue [#151](https://github.com/fini-net/template-repo/issues/151)
- **Related PR:** [#152](https://github.com/fini-net/template-repo/pull/152)

Copilot suggestion counts and listings show only unresolved threads, and
`copilot_refresh` resolves the old threads before requesting a fresh review, so
each refresh starts clean.

### v6.5 - Install gh-observer (2026-05-01)

- Fixes issue [#123](https://github.com/fini-net/template-repo/issues/123)
- **Related PR:** [#142](https://github.com/fini-net/template-repo/pull/142)

`install-prerequisites.sh` installs `gh-observer`, which `pr` has used since
v5.7. Without it, `pr` silently fell back to the slower polling loop.

## April 2026 - Guard rails

### v6.4 - Prerequisites Update and Cue Schema Fix (2026-04-23)

- Fixes issue [#118](https://github.com/fini-net/template-repo/issues/118)
- **Related PR:** [#131](https://github.com/fini-net/template-repo/pull/131)

`install-prerequisites.sh` checks for and installs `cue`, and the `.repo.toml`
schema rejects a `web_url` with extra path segments.

### v6.3 - Copilot Path Encoding and Portability Fixes (2026-04-23)

- Fixes issue [#114](https://github.com/fini-net/template-repo/issues/114)
- **Related PR:** [#130](https://github.com/fini-net/template-repo/pull/130)

Four `copilot.just` fixes: suggestion application works with both BSD and GNU
sed; backup filenames are unambiguous (URL-encoded); `copilot_pick` can't mix up
same-line suggestions in different files; and `copilot_refresh`'s poll loop is
sturdier.

### v6.2 - Template Sync Refinements (2026-04-23)

- Fixes issue [#116](https://github.com/fini-net/template-repo/issues/116)
- **Related PR:** [#129](https://github.com/fini-net/template-repo/pull/129)

`update_from_template` checksum-verifies each download before moving it into
place, files under a cleaned directory count as cleaned, and `checksums_verify`
fails clearly when neither `sha256sum` nor `shasum` is installed.

### v6.1 - Shell Escaping in repo_toml_generate (2026-04-23)

- Fixes issue [#117](https://github.com/fini-net/template-repo/issues/117)
- **Related PR:** [#126](https://github.com/fini-net/template-repo/pull/126)

`repo_toml_generate` produces valid output when `.repo.toml` values contain
shell metacharacters. The generated file now uses single-quoted values, which
source the same way.

### v6.0 - Claude Code Launch Recipe (2026-04-23)

- Fixes issue [#112](https://github.com/fini-net/template-repo/issues/112)
- **Related PR:** [#125](https://github.com/fini-net/template-repo/pull/125)

New `just claude` launches Claude Code from the repo root, so it always starts
with full project context no matter where you run it.

### v5.9 - PR Checks Requires Active Pull Request (2026-04-19)

- Fixes issue [#115](https://github.com/fini-net/template-repo/issues/115)
- **Fix PR:** [#122](https://github.com/fini-net/template-repo/pull/122)

`pr_checks` fails with a clear message outside of a PR instead of cryptic `gh`
errors, matching `pr_update` and `pr_verify`. (The guard had been accidentally
dropped in v5.7.)

## March 2026 - More resilience

### v5.8.1 - Executable permissions for template updates (2026-03-22)

- **Related PR:** [#110](https://github.com/fini-net/template-repo/pull/110)

`update_from_template` makes downloaded `.just/lib/*.sh` files executable, so no
manual `chmod +x` is needed.

### v5.8 - CRLF-Resilient PR Body Updates (2026-03-21)

- **Related PR:** [#107](https://github.com/fini-net/template-repo/pull/107)

`pr_update` handles PR descriptions with Windows-style CRLF line endings, which
GitHub's API occasionally returns and which could corrupt the update.

## February 2026 - Learn from experience

### v5.7 - Utilize gh observer extension (2026-02-16)

- **Related PR:** [#97](https://github.com/fini-net/template-repo/pull/97)

`pr` uses the [gh observer extension](https://github.com/fini-net/gh-observer)
to watch checks when it's installed.

## January 2026 - Avila Beach is awesome

### v5.6 - Release Version Validation (2026-01-30)

- **Related PR:** [#92](https://github.com/fini-net/template-repo/pull/92)

`just release` requires a version that starts with `v` and a digit, catching
typos like `just release 1.0.0` or `vNext` before anything gets created.
Tightened further in v9.7.

### v5.5 - Robust Copilot Suggestion Application (2026-01-28)

- Fixes issue [#76](https://github.com/fini-net/template-repo/issues/76)
- **Related PR:** [#88](https://github.com/fini-net/template-repo/pull/88)

`copilot_pick` can apply Copilot suggestions directly, with a preview, a
two-step confirmation, timestamped backups in `.just/copilot_backups/`
(gitignored), and an offer to push the result. New `copilot_rollback` restores
from those backups interactively.

### v5.3 - Configurable Release Workflow (2026-01-28)

- Fixes issue [#82](https://github.com/fini-net/template-repo/issues/82)
- **Related PR:** [#84](https://github.com/fini-net/template-repo/pull/84)

New `standard-release` flag in `.repo.toml`. Set it to `false` and `release` /
`release_age` print an informational message and exit 0, for projects with their
own release process. Unset or `true` keeps the standard behavior.

### v5.2 - Template Sync System (2026-01-27)

- Fixes issue [#55](https://github.com/fini-net/template-repo/issues/55)
- **Related PR:** [#83](https://github.com/fini-net/template-repo/pull/83)

New `.just/template-sync.just` lets derived repos pull template updates without
losing local changes. `update_from_template` only replaces files whose checksums
match a known template version and reports the rest; `checksums_verify` and
`checksums_diff` let you preview first. `checksums_generate` builds the manifest
(template-repo only).

### v5.1 - On-Demand Copilot Reviews (2026-01-XX)

- Fixes issue [#77](https://github.com/fini-net/template-repo/issues/77)
- **Related PR:** [#79](https://github.com/fini-net/template-repo/pull/79)

New `copilot_refresh` requests a fresh Copilot review on the current PR, waits
for it, and shows the suggestion count with a pointer to `copilot_pick`.

### v5.0 - Robust PR Body Updates with HTML Markers

- Fixes issue [#57](https://github.com/fini-net/template-repo/issues/57)
- **Related PR:** [#78](https://github.com/fini-net/template-repo/pull/78)

`pr_update` was rewritten so it can't eat your manual edits. Invisible HTML
markers bound the Done section, a `## Done` inside a code block no longer
confuses it, and older PRs get markers on their next update. Same interface,
much sturdier.

### v4.9 - Copilot Suggestion Count

- Fixes issue [#73](https://github.com/fini-net/template-repo/issues/73)
- **Related PR:** [#74](https://github.com/fini-net/template-repo/pull/74)

After checks finish, you get a "Total Copilot suggestions: N" summary, repeated
at the end of `claude_review` so you don't have to scroll back.

### v4.8 - Copilot Suggestion Picker

- Fixes issue [#67](https://github.com/fini-net/template-repo/issues/67)
- **Related PR:** [#72](https://github.com/fini-net/template-repo/pull/72)

New `copilot_pick` lets you browse Copilot review suggestions in a `gum` list
and read the full text of any one. Needs `gum` and `jq`.

### v4.6 - Conditional AI Review Display

- Fixes issue [#63](https://github.com/fini-net/template-repo/issues/63)
- **Related PR:** [#64](https://github.com/fini-net/template-repo/pull/64)

New `.just/repo-toml.just` module: `repo_toml_generate` writes `.repo.toml`
metadata as sourceable shell variables (gitignored, regenerated on demand) and
`repo_toml_check` reports when it's stale. `pr_checks` and `claude_review` only
show Copilot and Claude reviews when the `copilot-review` and `claude-review`
flags are on.

### v4.7 - Stale Review Detection

- Fixes issue [#69](https://github.com/fini-net/template-repo/issues/69)
- **Related PR:** [#70](https://github.com/fini-net/template-repo/pull/70)

`claude_review` warns when Claude's review predates your latest push, or when
there's no review at all, instead of presenting old feedback as current.

### v4.5 - Smart Polling for PR Checks

- Fixes issue [#60](https://github.com/fini-net/template-repo/issues/60)
- **Related PR:** [#61](https://github.com/fini-net/template-repo/pull/61)

The fixed 8-second wait after creating a PR became a poll every 2 seconds
(30-second timeout), so checks show up as soon as GitHub starts them.

## December 2025 - Finer refinements

### v4.4 - PR Update Blank Line Preservation

- **Related PR:** [#50](https://github.com/fini-net/template-repo/pull/50)

`pr_update` keeps the blank lines between sections after the Done section.

### v4.3 - Release Tag Visibility

- **Related PR:** [#49](https://github.com/fini-net/template-repo/pull/49)

`just release` pulls after creating the release, so the new tag is visible
locally right away. A tiny paper cut, removed.

### v4.2 - Prerequisites Installation Script

- **Related PR:** [#48](https://github.com/fini-net/template-repo/pull/48)

New `./.just/lib/install-prerequisites.sh` checks for every required tool (just,
gh, shellcheck, markdownlint-cli2, jq), installs them with Homebrew on macOS or
prints the commands for Linux, and shows what's present vs missing.

### v4.1 - Release Monitoring and Iteration Workflow

- **Related PR:** [#46](https://github.com/fini-net/template-repo/pull/46)

Three new recipes: `release_age` (how long since the last release, with a nudge
past 60 days), `claude_review` (Claude's latest PR comment on demand), and
`again` (push, update the PR description, and re-watch checks in one go).

## November 2025 - The Polish Updates

### v4.0 - PR Description Management

- **Related PR:** [#44](https://github.com/fini-net/template-repo/pull/44)

New `pr_update` refreshes the "Done" section of the PR description with the
current commits, and `pr_verify` appends timestamped verification output to a
"Verify" section. Both fail with a clear message outside of a PR.

### v3.9 - Shellcheck Error Fixes

- **Related PR:** [#40](https://github.com/fini-net/template-repo/pull/40)

Fixed the shellcheck warnings v3.8bis found in gh-process itself. Nothing
user-facing changed, but the AI reviewers have less trivial stuff to complain
about.

### v3.8bis - Shellcheck Integration

- **Related PRs:** [#37](https://github.com/fini-net/template-repo/pull/37),
  [#39](https://github.com/fini-net/template-repo/pull/39)

New `just shellcheck` extracts the bash scripts from every just recipe, runs
shellcheck on each, and reports which file and recipe each issue is in. Using
just to check just recipes is pretty meta, and it immediately found problems in
our own code (see v3.9).

### v3.8 - Git Alias Expansion

- **Related PR:** [#35](https://github.com/fini-net/template-repo/pull/35)

The recipes use standard git commands instead of my personal aliases (`stp`,
`pushup`, `co`), so they work out of the box for everyone.

### v3.7 - Pre-PR Hook Support

- **Related PRs:** [#32](https://github.com/fini-net/template-repo/pull/32),
  [#33](https://github.com/fini-net/template-repo/pull/33)

`pr` runs `.just/pr-hook.just` first if it exists, which is handy for projects
that need to rebuild something (like a Hugo site) before pushing.

### v3.6 - Quote Consistency

- **Related PR:** [#31](https://github.com/fini-net/template-repo/pull/31)

More consistent quoting, so branch names and paths with spaces behave.

### v3.5 - Spacing and Multi-Commit Handling

- **Related PR:** [#30](https://github.com/fini-net/template-repo/pull/30)

Branches with multiple commits behave consistently, plus some formatting
cleanup.

## October 2025 - The AI Review Update

### v3.4 - Graceful Failure Handling

- **Related PR:** [#26](https://github.com/fini-net/template-repo/pull/26)

Failing GitHub Actions no longer hide the review comments. You probably want the
AI reviews even more when things are broken.

### v3.3 - Copilot and Claude Review Integration

- **Related PR:** [#25](https://github.com/fini-net/template-repo/pull/25)

This was a big one: after PR checks finish, the Copilot and Claude review
comments show up right in the terminal. No more switching to the browser to see
what the bots think.

## August 2025 - The Safety Update

### v3.2 - Commit Verification

- **Related PR:** [#21](https://github.com/fini-net/template-repo/pull/21)

`pr` refuses to create a pull request from a branch with no commits. No more
accidental empty PRs.

### Faster PR Check Monitoring

- **Related PR:** [#20](https://github.com/fini-net/template-repo/pull/20)

The PR checks watcher polls every 5 seconds. GitHub's API might be lazy, but we
don't have to be.

## June 2025 - The Beginning of this file

### v3.1 - Initial Release

- **Related PR:** [#11](https://github.com/fini-net/template-repo/pull/11)

The Git/GitHub workflow recipes (`sync`, `pr`, `merge`, `branch`, `prweb`,
`release`, `pr_checks`) moved out of the main justfile into
`.just/gh-process.just`, along with the sanity-check helpers (`_on_a_branch`,
`_main_branch`, `_has_commits`, and friends) that keep you from footgunning
yourself.

---

## Pre-history

Earlier versions of this code came from the `/justfile` in [this
repo](https://github.com/fini-net/template-repo/blob/main/justfile) and some of
my other repos, primarily
[www-chicks-net](https://github.com/chicks-net/www-chicks-net/blob/main/justfile).
It all started [very
simply](https://github.com/chicks-net/www-chicks-net/commit/06f28b13d82e445951b10af1a57488a1dc9e1069).

I think there were some 2.x versions, but I haven't rediscovered them.
