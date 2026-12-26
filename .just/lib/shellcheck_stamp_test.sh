#!/usr/bin/env bash
# Test suite for the shellcheck result stamp (pre-commit hook + PR-time
# skip).
#
# The stamp's correctness argument is deterministic replay: the
# fingerprint covers names + contents of every file the recipe lints
# (the root justfile and .just/*.just) plus the shellcheck version, so
# a skip can only happen on inputs identical to a run that already
# passed. The tests pin that contract end to end:
#
#   - source assertions (always run): the shellcheck recipe sources the
#     stamp library, skips on a fresh stamp, writes one only on the
#     all-pass path; pr-hook still consumes the cache-aware recipe;
#     the .githooks/pre-commit shim exists, is executable, filters on
#     staged paths, and calls the recipe; hooks.just wires
#     core.hooksPath; clean_template and CLEANED_FILES both carry the
#     new test script (the #381 drift guard's static mirror)
#   - library-mode: fingerprint stability, content/file-set
#     sensitivity, the #483 review cases (sourced lib scripts,
#     .shellcheckrc, repo-toml.sh presence all bust the fingerprint,
#     SHELLCHECK_OPTS and out-of-repo rc files are inputs too (HOME
#     and XDG config alike), an
#     unreadable input, a silent hasher, or a failing mktemp all
#     fail closed with no
#     partial hash, no RETURN trap lingers after any call (bash
#     traps are shell-global - the pinned lesson of the reverted
#     round-8 approach), and the
#     precomputed-argument stamp_write stamps what the lint examined),
#     the write -> fresh -> mutate -> stale lifecycle, and the
#     refuse-to-write-when-.cache-is-unignored guard (drives the
#     real .just/lib/shellcheck_stamp.sh in scratch git repos)
#   - recipe-mode: drives the real shellcheck recipe in sandbox
#     workspaces - clean run writes the stamp, second run skips, a
#     failing recipe exits 1 without writing or clobbering the stamp,
#     repo-toml.sh appearing after a stub-path stamp forces a re-lint,
#     'just shellcheck_fresh' forces a full run, and an unignored
#     .cache yields a warning instead of a stamp
#   - hook-mode: scratch git repos with core.hooksPath aimed at a copy
#     of .githooks - justfile commits fire the lint, docs-only commits
#     stay silent, a .shellcheckrc-only commit fires too (a fingerprint
#     input, #483 round 2), a missing 'just' on PATH refuses the
#     commit with a hint, a failing lint blocks the commit, a fresh
#     stamp lets the hook's recipe invocation skip; plus
#     hooks_install / hooks_uninstall round-trip and the guards:
#     clobber refusal, .git/hooks takeover warning, ./.githooks
#     normalization, the scoped config probes (a global-only
#     hooksPath uninstalls with a note instead of crashing, and a
#     global value is noted but never touched), and a foreign
#     repo-local hooksPath left alone by uninstall (#483 round 5)
#
# Mirrors asciinema_cache_test.sh: tool-gated sections skip rather
# than fail when just/git/shellcheck are missing.
set -euo pipefail

# Color codes
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly NORMAL='\033[0m'

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
readonly REPO_ROOT
readonly SHELLCHECK_JUST="$REPO_ROOT/.just/shellcheck.just"
readonly STAMP_LIB="$REPO_ROOT/.just/lib/shellcheck_stamp.sh"
readonly HOOK_SHIM="$REPO_ROOT/.githooks/pre-commit"
readonly GH_PROCESS="$REPO_ROOT/.just/gh-process.just"
readonly HOOKS_JUST="$REPO_ROOT/.just/hooks.just"

passed=0
failed=0
skipped=0

pass() {
	echo -e "${GREEN}✓${NORMAL} $1"
	((passed += 1))
}

fail() {
	echo -e "${RED}✗${NORMAL} $1"
	((failed += 1))
}

# Report a recipe-mode case: $1 label, $2 accumulated problem string,
# $3 captured output (printed on failure for debugging).
report_recipe_case() {
	local label="$1" problems="$2" out="$3"

	if [[ -z "$problems" ]]; then
		pass "$label"
	else
		fail "$label - $problems"
		echo "    --- case output ---"
		echo "    ${out//$'\n'/$'\n'    }"
		echo "    --- end output ---"
	fi
}

recipe_tools_available() {
	local tool
	for tool in "$@"; do
		command -v "$tool" >/dev/null 2>&1 || return 1
	done
	return 0
}

# The fingerprint library needs a hasher (sha256sum or shasum); both
# gates share this check so the skip message can name the reason.
hasher_available() {
	command -v sha256sum >/dev/null 2>&1 || command -v shasum >/dev/null 2>&1
}

# Run a command inside a workspace with repo discovery pinned there and
# the user's global/system git config disabled, so check-ignore
# answers (and thus stamp writes) are deterministic.
run_in_ws() {
	local ws="$1"
	shift

	(
		cd "$ws" || exit 1
		GIT_CEILING_DIRECTORIES="$ws" \
		GIT_CONFIG_GLOBAL=/dev/null \
		GIT_CONFIG_SYSTEM=/dev/null \
			"$@"
	)
}

# Like run_in_ws, but points GIT_CONFIG_GLOBAL at a real scratch
# config file so scope-aware behavior (local vs global git config)
# can be exercised deterministically - the #483 round 2 fixes hinge
# on telling the two scopes apart.
run_in_ws_global() {
	local ws="$1" globalcfg="$2"
	shift 2

	(
		cd "$ws" || exit 1
		GIT_CEILING_DIRECTORIES="$ws" \
		GIT_CONFIG_GLOBAL="$globalcfg" \
		GIT_CONFIG_SYSTEM=/dev/null \
			"$@"
	)
}

# Invoke a stamp-library function inside a workspace: the library is
# sourced in a child shell so every call runs against the pristine
# file state of $ws, exactly like the recipe sources it. The bash -c
# payload is single-quoted on purpose - "$1" must reach the child
# unexpanded.
# shellcheck disable=SC2016  # the $1 belongs to the child bash, not this harness
run_stamp_fn() {
	local ws="$1" fn="$2"

	run_in_ws "$ws" bash -c 'source "$1"; '"$fn" _ "$STAMP_LIB"
}

# ---------------------------------------------------------------------------
# source assertions - always run
# ---------------------------------------------------------------------------

# The recipe must consult the stamp before linting, record clean runs,
# and expose a force escape hatch.
test_shellcheck_wiring() {
	local problems="" label="shellcheck.just wires skip-on-fresh, write-on-clean, and shellcheck_fresh"

	grep -q 'source \.just/lib/shellcheck_stamp\.sh' "$SHELLCHECK_JUST" \
		|| problems+="recipe does not source the stamp library; "
	grep -q 'stamp_is_fresh' "$SHELLCHECK_JUST" \
		|| problems+="recipe never calls stamp_is_fresh; "
	# fixed-string greps: the $ literals are the thing being pinned
	# shellcheck disable=SC2016  # recipe text under test, not expansion
	grep -qF 'STAMP_FP=$(stamp_fingerprint) || STAMP_FP=""' "$SHELLCHECK_JUST" \
		|| problems+="recipe lost the pre-lint fingerprint capture; "
	# shellcheck disable=SC2016  # recipe text under test, not expansion
	grep -qF 'stamp_write "$STAMP_FP" || true' "$SHELLCHECK_JUST" \
		|| problems+="recipe lost the best-effort stamp_write of the pre-lint capture; "
	grep -q 'is fresh) - skipping' "$SHELLCHECK_JUST" \
		|| problems+="skip message marker missing; "
	grep -q '^shellcheck_fresh:' "$SHELLCHECK_JUST" \
		|| problems+="shellcheck_fresh recipe missing; "

	report_recipe_case "$label" "$problems" "grep on $SHELLCHECK_JUST"
}

# The PR flow must go through the cache-aware recipe unchanged - the
# stamp is the whole integration between the hook and _pr-hook.
test_prhook_wiring() {
	local problems="" label="pr-hook.just still consumes the cache-aware shellcheck recipe"

	grep -q 'just shellcheck' "$REPO_ROOT/.just/pr-hook.just" \
		|| problems+="pr-hook no longer calls 'just shellcheck'; "

	report_recipe_case "$label" "$problems" "grep on .just/pr-hook.just"
}

# The shim: tracked, executable (a lost exec bit silently disables
# hooks on fresh clones), silent when nothing relevant is staged, and
# delegating to the recipe otherwise.
test_hook_shim() {
	local problems="" label=".githooks/pre-commit exists, is executable, filters staged paths, calls the recipe"

	[[ -f "$HOOK_SHIM" ]] || problems+="shim missing; "
	[[ -x "$HOOK_SHIM" ]] || problems+="shim not executable; "
	grep -q 'git diff --cached --quiet -- justfile \.just \.shellcheckrc' "$HOOK_SHIM" \
		|| problems+="staged-pathspec filter missing (.shellcheckrc must fire too - #483 round 2); "
	if grep -q 'git diff --cached --quiet -- justfile \.just[[:space:]]*$' "$HOOK_SHIM"; then
		problems+="pathspec lost .shellcheckrc from the trigger set; "
	fi
	grep -q 'exec just shellcheck' "$HOOK_SHIM" \
		|| problems+="shim does not invoke 'just shellcheck'; "

	# the hook's pathspec and the fingerprint's input list are two
	# statements of the same contract; nothing structural ties them
	# together, so pin the shared tokens on both sides - a drift on
	# either side fails this assertion (#483 review round 7)
	local tok
	for tok in justfile '.just' '.shellcheckrc'; do
		if ! grep -qF -- "$tok" "$HOOK_SHIM"; then
			problems+="hook pathspec lost '$tok'; "
		fi
		if ! grep -qF -- "$tok" "$STAMP_LIB"; then
			problems+="fingerprint input list lost '$tok'; "
		fi
	done

	report_recipe_case "$label" "$problems" "grep on $HOOK_SHIM"
}

# hooks_install must point core.hooksPath at the tracked directory, and
# the root justfile must import the module.
test_hooks_module_wiring() {
	local problems="" label="hooks.just sets core.hooksPath; justfile imports the module"

	grep -q 'git config core\.hooksPath \.githooks' "$HOOKS_JUST" \
		|| problems+="hooks_install no longer sets core.hooksPath; "
	grep -q "import.*hooks\.just" "$REPO_ROOT/justfile" \
		|| problems+="justfile lost the hooks.just import; "

	report_recipe_case "$label" "$problems" "grep on $HOOKS_JUST and justfile"
}

# The #381 drift guard only fires at checksums_generate time; this
# static mirror catches a new test script that forgot either half.
test_cleaned_files_sync() {
	local problems="" label="CLEANED_FILES and clean_template both list shellcheck_stamp_test.sh"

	grep -q '"\.just/lib/shellcheck_stamp_test\.sh"' "$REPO_ROOT/.just/lib/generate_checksums.sh" \
		|| problems+="CLEANED_FILES entry missing; "
	grep -q 'shellcheck_stamp_test\.sh' "$REPO_ROOT/.just/clean-template.just" \
		|| problems+="clean_template removal block missing; "

	report_recipe_case "$label" "$problems" "grep on generate_checksums.sh and clean-template.just"
}

# ---------------------------------------------------------------------------
# library-mode - drive the real stamp library in scratch repos
# ---------------------------------------------------------------------------

test_fingerprint_behavior() {
	local ws="" fp1="" fp2="" fp3="" problems=""
	local label="fingerprint is stable, content-sensitive, and file-set-sensitive"

	ws=$(mktemp -d -t stamp_fp.XXXXXX)
	mkdir -p "$ws/.just"
	printf '%s\n' "hello:" "    #!/usr/bin/env bash" "    echo hi" >"$ws/justfile"
	printf '%s\n' "recipe:" "    #!/usr/bin/env bash" "    echo there" >"$ws/.just/mod.just"

	fp1=$(cd "$ws" && stamp_fingerprint) || problems+="first fingerprint call failed; "
	fp2=$(cd "$ws" && stamp_fingerprint) || problems+="second fingerprint call failed; "
	[[ -n "$fp1" ]] || problems+="fingerprint empty; "
	[[ "$fp1" == "$fp2" ]] || problems+="fingerprint not stable across calls; "

	printf '%s\n' "hello:" "    #!/usr/bin/env bash" "    echo changed" >"$ws/justfile"
	fp3=$(cd "$ws" && stamp_fingerprint) || problems+="third fingerprint call failed; "
	[[ "$fp1" != "$fp3" ]] || problems+="fingerprint insensitive to content change; "

	printf '%s\n' "more:" "    #!/usr/bin/env bash" "    echo more" >"$ws/.just/added.just"
	fp1=$(cd "$ws" && stamp_fingerprint) || problems+="fourth fingerprint call failed; "
	[[ "$fp1" != "$fp3" ]] || problems+="fingerprint insensitive to file-set change; "

	report_recipe_case "$label" "$problems" "library fingerprint in $ws"
	rm -rf "$ws"
}

# The Claude review of #483: the lint follows 'source' lines with -x
# and reads .shellcheckrc and the resolved repo-toml.sh, so all of
# those are lint inputs. A stale-tolerant fingerprint would mask a
# failure introduced in one of them - these cases pin that it does
# not.
test_fingerprint_covers_lint_inputs() {
	local ws="" fp1="" fp2="" problems=""
	local label="fingerprint covers sourced lib scripts, .shellcheckrc, and repo-toml.sh"

	ws=$(mktemp -d -t stamp_inputs.XXXXXX)
	mkdir -p "$ws/.just/lib"
	printf '%s\n' "hello:" "    #!/usr/bin/env bash" "    echo hi" >"$ws/justfile"
	printf '%s\n' "dep() { :; }" >"$ws/.just/lib/dep.sh"

	fp1=$(cd "$ws" && stamp_fingerprint) || problems+="baseline fingerprint failed; "

	# a change inside a sourced lib script is a lint-input change
	printf '%s\n' "dep() { echo two; }" >"$ws/.just/lib/dep.sh"
	fp2=$(cd "$ws" && stamp_fingerprint) || problems+="lib-change fingerprint failed; "
	[[ "$fp1" != "$fp2" ]] || problems+="fingerprint insensitive to lib script change; "

	# .shellcheckrc appearing changes what the tool flags
	printf '%s\n' "disable=SC2086" >"$ws/.shellcheckrc"
	fp1=$(cd "$ws" && stamp_fingerprint) || problems+="rc fingerprint failed; "
	[[ "$fp1" != "$fp2" ]] || problems+="fingerprint insensitive to .shellcheckrc appearing; "

	# and the resolved repo-toml.sh appearing (stub path -> real file)
	printf '%s\n' "REPO_DESCRIPTION=''" >"$ws/.just/repo-toml.sh"
	fp2=$(cd "$ws" && stamp_fingerprint) || problems+="repo-toml fingerprint failed; "
	[[ "$fp1" != "$fp2" ]] || problems+="fingerprint insensitive to repo-toml.sh appearing; "

	report_recipe_case "$label" "$problems" "library fingerprint in $ws"
	rm -rf "$ws"
}

# #483 review round 6: environment configuration is a lint input too.
# SHELLCHECK_OPTS and the rc files outside the repo (ancestor
# directories, $HOME) change what the tool flags, so they must bust
# the fingerprint like any file under version control would.
test_fingerprint_covers_environment() {
	local ws="" fakehome="" fp1="" fp2="" problems=""
	local label="fingerprint covers SHELLCHECK_OPTS and out-of-repo rc files (#483 round 6)"

	ws=$(mktemp -d -t stamp_env.XXXXXX)
	fakehome="$ws/fakehome"
	mkdir -p "$ws/.just" "$fakehome"
	printf '%s\n' "hello:" "    #!/usr/bin/env bash" "    echo hi" >"$ws/justfile"

	fp1=$(cd "$ws" && stamp_fingerprint) || problems+="baseline fingerprint failed; "

	# SHELLCHECK_OPTS changes what the tool flags - subshell export
	# so the harness env stays clean
	fp2=$(export SHELLCHECK_OPTS="-o all"; cd "$ws" && stamp_fingerprint) \
		|| problems+="SHELLCHECK_OPTS fingerprint failed; "
	[[ "$fp1" != "$fp2" ]] \
		|| problems+="fingerprint insensitive to SHELLCHECK_OPTS; "

	# an rc file in $HOME (outside the repo) is on the tool's search
	# path - a HOME override keeps the harness's real home out of it
	printf '%s\n' "disable=SC2086" >"$fakehome/.shellcheckrc"
	fp2=$(HOME="$fakehome"; cd "$ws" && stamp_fingerprint) \
		|| problems+="HOME-rc fingerprint failed; "
	[[ "$fp1" != "$fp2" ]] \
		|| problems+="fingerprint insensitive to a HOME rc file; "

	# the XDG config rc is honored too (#483 round 8) - override
	# XDG_CONFIG_HOME so the harness's real one stays out of it
	mkdir -p "$ws/fakexdg"
	printf '%s\n' "disable=SC2034" >"$ws/fakexdg/shellcheckrc"
	fp2=$(export XDG_CONFIG_HOME="$ws/fakexdg"; cd "$ws" && stamp_fingerprint) \
		|| problems+="XDG-rc fingerprint failed; "
	[[ "$fp1" != "$fp2" ]] \
		|| problems+="fingerprint insensitive to an XDG rc file; "

	# with neither HOME nor XDG_CONFIG_HOME set the XDG rc is skipped
	# (no /.config fallback, #518) and the fingerprint still works
	fp2=$(unset HOME XDG_CONFIG_HOME; cd "$ws" && stamp_fingerprint) \
		|| problems+="no-HOME fingerprint failed; "
	[[ -n "$fp2" ]] || problems+="no-HOME fingerprint empty; "

	report_recipe_case "$label" "$problems" "library fingerprint in $ws"
	rm -rf "$ws"
}

# #483 review round 6: stamp_write with a precomputed argument stamps
# exactly what the caller captured BEFORE the lint - an edit made
# mid-lint can no longer leave a stamp for content the run never saw.
# The stamp matching the pre-edit state (and NOT the post-edit tree)
# is the whole point.
test_stamp_write_precomputed() {
	local ws="" fp1="" fp2="" problems="" fresh_rc=0
	local label="stamp_write stamps the pre-lint capture, not the post-edit tree (#483 round 6)"

	ws=$(mktemp -d -t stamp_precmp.XXXXXX)
	mkdir -p "$ws/.just"
	printf '%s\n' "hello:" "    #!/usr/bin/env bash" "    echo hi" >"$ws/justfile"
	git -C "$ws" init -q
	printf '%s\n' '/.cache' >"$ws/.gitignore"

	fp1=$(cd "$ws" && stamp_fingerprint) || problems+="pre-lint fingerprint failed; "

	# simulate a file edited while the lint runs
	printf '%s\n' "hello:" "    #!/usr/bin/env bash" "    echo edited" >"$ws/justfile"

	if ! (cd "$ws" && stamp_write "$fp1"); then
		problems+="precomputed stamp_write failed; "
	fi
	if [[ "$(cat "$ws/.cache/shellcheck.stamp")" != "$fp1" ]]; then
		problems+="stamp does not hold the pre-lint capture; "
	fi

	# the stamp reflects the pre-edit state, so the post-edit tree is
	# stale - the next run lints rather than skipping
	fresh_rc=0
	(cd "$ws" && stamp_is_fresh) || fresh_rc=$?
	[[ "$fresh_rc" -ne 0 ]] \
		|| problems+="post-edit tree incorrectly considered fresh; "

	# the no-argument form still recomputes (library callers, tests)
	if ! (cd "$ws" && stamp_write); then
		problems+="recomputing stamp_write failed; "
	fi
	fp2=$(cat "$ws/.cache/shellcheck.stamp")
	[[ -n "$fp2" && "$fp2" != "$fp1" ]] \
		|| problems+="no-argument form did not recompute; "

	report_recipe_case "$label" "$problems" "library lifecycle in $ws"
	rm -rf "$ws"
}

# #483 review round 7: a failing or silent hasher must not yield an
# empty fingerprint on rc 0 - that could be stamped and later
# compared empty-to-empty as "fresh". A sha256sum shim that always
# fails proves the function returns 1 with a warning instead.
test_fingerprint_fails_closed_on_silent_hasher() {
	local ws="" out="" rc=0 problems=""
	local label="fingerprint fails closed when the hasher fails (#483 round 7)"

	ws=$(mktemp -d -t stamp_silent.XXXXXX)
	mkdir -p "$ws/.just" "$ws/shims"
	printf '%s\n' "hello:" "    #!/usr/bin/env bash" "    echo hi" >"$ws/justfile"

	cat >"$ws/shims/sha256sum" <<'SHIM'
#!/usr/bin/env bash
exit 1
SHIM
	chmod +x "$ws/shims/sha256sum"

	out=$(cd "$ws" && PATH="$ws/shims:$PATH" stamp_fingerprint 2>&1) || rc=$?
	[[ $rc -ne 0 ]] || problems+="fingerprint succeeded with a failing hasher; "
	grep -q 'hasher produced no output' <<<"$out" \
		|| problems+="missing: silent-hasher warning; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# #483 review round 8: even the temp file creation degrades to "no
# caching" with a warning - a failing mktemp must not abort the
# function silently under the caller's set -e.
test_fingerprint_fails_closed_on_mktemp_failure() {
	local ws="" out="" rc=0 problems=""
	local label="fingerprint fails closed when mktemp fails (#483 round 8)"

	ws=$(mktemp -d -t stamp_notmp.XXXXXX)
	mkdir -p "$ws/.just" "$ws/shims"
	printf '%s\n' "hello:" "    #!/usr/bin/env bash" "    echo hi" >"$ws/justfile"

	cat >"$ws/shims/mktemp" <<'SHIM'
#!/usr/bin/env bash
exit 1
SHIM
	chmod +x "$ws/shims/mktemp"

	out=$(cd "$ws" && PATH="$ws/shims:$PATH" stamp_fingerprint 2>&1) || rc=$?
	[[ $rc -ne 0 ]] || problems+="fingerprint succeeded with a failing mktemp; "
	grep -q 'could not create a temp file' <<<"$out" \
		|| problems+="missing: mktemp-failure warning; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# #483 review round 10: bash traps are shell-global, not
# function-local. A RETURN trap set inside stamp_fingerprint (the
# round-8 approach) stayed installed after the function returned and
# fired again on later source completions, with $stream out of
# scope - an unbound-variable abort under set -u, waiting for any
# future 'source' call. The library now cleans up explicitly on
# every path, so after any call there must be no RETURN trap
# installed at all, and later function calls and source completions
# must survive under set -u.
test_fingerprint_leaves_no_lingering_trap() {
	local ws="" out="" rc=0 problems=""
	local label="fingerprint leaves no RETURN trap installed (round-10 fix)"

	ws=$(mktemp -d -t stamp_trap.XXXXXX)
	mkdir -p "$ws/.just"
	printf '%s\n' "hello:" "    #!/usr/bin/env bash" "    echo hi" >"$ws/justfile"

	out=$(cd "$ws" && stamp_fingerprint >/dev/null 2>&1; \
		no_op_fn() { :; }; no_op_fn; \
		. /dev/null; \
		trap -p RETURN) || rc=$?
	[[ $rc -eq 0 ]] || problems+="later function/source call failed under set -u (rc=$rc); "
	[[ -z "$out" ]] || problems+="a RETURN trap is still installed after the call; "

	report_recipe_case "$label" "$problems" "trap state after stamp_fingerprint in $ws"
	rm -rf "$ws"
}

test_stamp_lifecycle() {
	local ws="" out="" fresh_rc=0 problems=""
	local label="stamp lifecycle: missing -> write -> fresh -> mutate -> stale -> corrupt -> stale"

	ws=$(mktemp -d -t stamp_life.XXXXXX)
	mkdir -p "$ws/.just"
	printf '%s\n' "hello:" "    #!/usr/bin/env bash" "    echo hi" >"$ws/justfile"
	git -C "$ws" init -q
	printf '%s\n' '/.cache' >"$ws/.gitignore"

	fresh_rc=0
	run_stamp_fn "$ws" stamp_is_fresh || fresh_rc=$?
	[[ "$fresh_rc" -ne 0 ]] || problems+="is_fresh returned 0 with no stamp; "

	out=$(run_stamp_fn "$ws" stamp_write 2>&1)
	[[ -f "$ws/.cache/shellcheck.stamp" ]] \
		|| problems+="stamp not written (output: $out); "

	fresh_rc=0
	run_stamp_fn "$ws" stamp_is_fresh || fresh_rc=$?
	[[ "$fresh_rc" -eq 0 ]] || problems+="is_fresh false right after write; "

	printf '%s\n' "hello:" "    #!/usr/bin/env bash" "    echo changed" >"$ws/justfile"
	fresh_rc=0
	run_stamp_fn "$ws" stamp_is_fresh || fresh_rc=$?
	[[ "$fresh_rc" -ne 0 ]] || problems+="is_fresh true after input change; "

	# corrupt the stamp: anything unparsable-as-current is stale, never
	# a false skip
	printf 'garbage\n' >"$ws/.cache/shellcheck.stamp"
	fresh_rc=0
	run_stamp_fn "$ws" stamp_is_fresh || fresh_rc=$?
	[[ "$fresh_rc" -ne 0 ]] || problems+="is_fresh true with a corrupt stamp; "

	report_recipe_case "$label" "$problems" "library lifecycle in $ws"
	rm -rf "$ws"
}

test_write_refuses_unignored() {
	local ws="" out="" problems=""
	local label="stamp_write refuses (warns, rc 0) when .cache is not gitignored"

	ws=$(mktemp -d -t stamp_unign.XXXXXX)
	mkdir -p "$ws/.just"
	printf '%s\n' "hello:" "    #!/usr/bin/env bash" "    echo hi" >"$ws/justfile"
	git -C "$ws" init -q

	out=$(run_stamp_fn "$ws" stamp_write 2>&1)
	[[ ! -f "$ws/.cache/shellcheck.stamp" ]] \
		|| problems+="stamp written although .cache is unignored; "
	grep -q "not gitignored" <<<"$out" \
		|| problems+="refusal warning missing (output: $out); "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# ---------------------------------------------------------------------------
# recipe-mode - drive the real shellcheck recipe in sandbox workspaces
# ---------------------------------------------------------------------------

# Build a sandbox importing the real shellcheck.just + stamp library.
# ignored=yes seeds /.cache in .gitignore; ignored=no leaves .cache
# unignored so the stamp-write refusal path fires.
build_recipe_workspace() {
	local ws="$1" ignored="${2:-yes}"

	mkdir -p "$ws/.just/lib"
	cp "$SHELLCHECK_JUST" "$ws/.just/"
	cp "$STAMP_LIB" "$ws/.just/lib/"

	{
		printf '%s\n' "import '.just/shellcheck.just'"
		printf '%s\n' ""
		printf '%s\n' "hello:"
		printf '%s\n' "    #!/usr/bin/env bash"
		printf '%s\n' "    echo hi"
	} >"$ws/justfile"

	if [[ "$ignored" == "yes" ]]; then
		printf '%s\n' '/.cache' >"$ws/.gitignore"
	fi

	git -C "$ws" init -q
}

# Append a recipe that trips shellcheck (unquoted expansion -> SC2086).
add_failing_recipe() {
	local ws="$1"

	{
		printf '%s\n' ""
		printf '%s\n' "bad:"
		printf '%s\n' "    #!/usr/bin/env bash"
		printf '%s\n' "    x=\"a b\""
		printf '%s\n' "    ls \$x"
	} >>"$ws/justfile"
}

test_recipe_stamp_lifecycle() {
	local ws="" out="" rc=0 problems=""
	local label="recipe: clean run writes stamp, second run skips, input change re-lints"

	ws=$(mktemp -d -t stamp_recipe.XXXXXX)
	build_recipe_workspace "$ws"

	out=$(run_in_ws "$ws" just shellcheck 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="first run exit $rc (want 0); "
	grep -q 'Running shellcheck on bash scripts' <<<"$out" \
		|| problems+="first run did not do a full lint; "
	[[ -f "$ws/.cache/shellcheck.stamp" ]] \
		|| problems+="clean run left no stamp; "

	out=$(run_in_ws "$ws" just shellcheck 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="second run exit $rc (want 0); "
	grep -q 'is fresh) - skipping' <<<"$out" \
		|| problems+="second run did not print the skip note; "
	if grep -q 'Running shellcheck on bash scripts' <<<"$out"; then
		problems+="second run re-ran the full lint; "
	fi

	# any input change (even a lint-clean one) must invalidate the skip
	printf '%s\n' "# harmless comment" >>"$ws/justfile"
	out=$(run_in_ws "$ws" just shellcheck 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="third run exit $rc (want 0); "
	grep -q 'Running shellcheck on bash scripts' <<<"$out" \
		|| problems+="input change did not re-run the full lint; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

test_recipe_failure_never_stamps() {
	local ws="" out="" rc=0 problems="" stamped=""
	local label="recipe: failing lint exits 1 and neither writes nor clobbers the stamp"

	ws=$(mktemp -d -t stamp_fail.XXXXXX)
	build_recipe_workspace "$ws"

	# failing first: no stamp may appear
	add_failing_recipe "$ws"
	out=$(run_in_ws "$ws" just shellcheck 2>&1) || rc=$?
	[[ $rc -eq 1 ]] || problems+="failing run exit $rc (want 1); "
	[[ ! -f "$ws/.cache/shellcheck.stamp" ]] \
		|| problems+="failing run wrote a stamp; "

	# fix the failure, get a clean stamp, then re-break: the earlier
	# stamp must survive the failing run untouched
	printf '%s\n' "" "# fixed" >"$ws/justfile.bak"
	sed -e '/^bad:/,$d' "$ws/justfile" >"$ws/justfile.fixed"
	mv "$ws/justfile.fixed" "$ws/justfile"
	rm -f "$ws/justfile.bak"
	rc=0
	out=$(run_in_ws "$ws" just shellcheck 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="clean re-run exit $rc (want 0); "
	[[ -f "$ws/.cache/shellcheck.stamp" ]] || problems+="clean run left no stamp; "
	stamped=$(cat "$ws/.cache/shellcheck.stamp" 2>/dev/null || echo "__missing__")

	add_failing_recipe "$ws"
	out=$(run_in_ws "$ws" just shellcheck 2>&1) || rc=$?
	[[ $rc -eq 1 ]] || problems+="re-broken run exit $rc (want 1); "
	[[ "$(cat "$ws/.cache/shellcheck.stamp" 2>/dev/null)" == "$stamped" ]] \
		|| problems+="failing run clobbered the existing stamp; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

test_recipe_fresh_forces() {
	local ws="" out="" rc=0 problems=""
	local label="recipe: shellcheck_fresh busts a fresh stamp and re-lints"

	ws=$(mktemp -d -t stamp_fresh.XXXXXX)
	build_recipe_workspace "$ws"

	out=$(run_in_ws "$ws" just shellcheck 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="setup run exit $rc (want 0); "

	out=$(run_in_ws "$ws" just shellcheck_fresh 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="shellcheck_fresh exit $rc (want 0); "
	grep -q 'Busting .cache/shellcheck.stamp' <<<"$out" \
		|| problems+="fresh run did not announce the stamp bust; "
	grep -q 'Running shellcheck on bash scripts' <<<"$out" \
		|| problems+="fresh run did not do a full lint; "

	# the fresh recipe re-stamps on its clean run: the next plain
	# invocation must skip again (#483 review round 10 suggestion)
	rc=0
	out=$(run_in_ws "$ws" just shellcheck 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="post-fresh run exit $rc (want 0); "
	grep -q 'is fresh) - skipping' <<<"$out" \
		|| problems+="fresh run did not re-create the stamp; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

test_recipe_repotoml_presence_busts_stamp() {
	local ws="" out="" rc=0 problems=""
	local label="recipe: repo-toml.sh appearing after a stub-path stamp forces a re-lint"

	ws=$(mktemp -d -t stamp_rt.XXXXXX)
	build_recipe_workspace "$ws"

	# workspace has no repo-toml.sh and no cue: the recipe's stub path
	# runs, the fingerprint records the absent-token, the run stamps
	out=$(run_in_ws "$ws" just shellcheck 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="stub-path run exit $rc (want 0); "
	[[ -f "$ws/.cache/shellcheck.stamp" ]] \
		|| problems+="stub-path run left no stamp; "

	# the resolved file appearing is a lint-input change (real vs
	# stub): the skip must not fire
	printf '%s\n' "REPO_DESCRIPTION=''" >"$ws/.just/repo-toml.sh"
	out=$(run_in_ws "$ws" just shellcheck 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="post-appearance run exit $rc (want 0); "
	grep -q 'Running shellcheck on bash scripts' <<<"$out" \
		|| problems+="repo-toml.sh appearing did not bust the skip; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

test_recipe_missing_lib_degrades() {
	local ws="" out="" rc=0 problems=""
	local label="recipe: missing stamp library degrades to a warning + full lint"

	ws=$(mktemp -d -t stamp_nolib.XXXXXX)
	build_recipe_workspace "$ws"
	rm -f "$ws/.just/lib/shellcheck_stamp.sh"

	# partial sync: the recipe is present, the library is not. The lint
	# is the job; caching is an optimization - so warn and run fully.
	out=$(run_in_ws "$ws" just shellcheck 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="run exit $rc (want 0); "
	grep -q 'result caching disabled' <<<"$out" \
		|| problems+="missing-lib warning missing; "
	grep -q 'Running shellcheck on bash scripts' <<<"$out" \
		|| problems+="run did not do a full lint; "
	[[ ! -f "$ws/.cache/shellcheck.stamp" ]] \
		|| problems+="stamp written without the library; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

test_recipe_unignored_cache() {
	local ws="" out="" rc=0 problems=""
	local label="recipe: unignored .cache still lints clean, warns, and writes no stamp"

	ws=$(mktemp -d -t stamp_unign2.XXXXXX)
	build_recipe_workspace "$ws" no

	out=$(run_in_ws "$ws" just shellcheck 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="run exit $rc (want 0); "
	grep -q 'not gitignored' <<<"$out" \
		|| problems+="unignored-.cache warning missing; "
	[[ ! -f "$ws/.cache/shellcheck.stamp" ]] \
		|| problems+="stamp written although .cache is unignored; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# ---------------------------------------------------------------------------
# hook-mode - drive the real .githooks/pre-commit via core.hooksPath
# ---------------------------------------------------------------------------

build_hook_workspace() {
	local ws="$1"

	build_recipe_workspace "$ws"
	mkdir -p "$ws/.githooks"
	cp "$HOOK_SHIM" "$ws/.githooks/pre-commit"
	chmod +x "$ws/.githooks/pre-commit"

	git -C "$ws" config core.hooksPath .githooks
	git -C "$ws" config user.email stamp-test@example.com
	git -C "$ws" config user.name "Stamp Test"

	# seed commit: --no-verify because 'git diff --cached' against a
	# non-existent HEAD is not a behavior worth pinning a test to
	git -C "$ws" add -A
	git -C "$ws" commit -q --no-verify -m "seed"
}

test_hook_fires_on_justfile_commit() {
	local ws="" out="" rc=0 problems=""
	local label="hook: justfile commit runs the lint and leaves a stamp"

	ws=$(mktemp -d -t stamp_hook1.XXXXXX)
	build_hook_workspace "$ws"

	printf '%s\n' "# touch the lint inputs" >>"$ws/justfile"
	git -C "$ws" add justfile
	out=$(run_in_ws "$ws" git commit -m "touch justfile" 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="commit exit $rc (want 0); "
	grep -q 'Running shellcheck on bash scripts' <<<"$out" \
		|| problems+="hook did not run the lint; "
	[[ -f "$ws/.cache/shellcheck.stamp" ]] \
		|| problems+="hook run left no stamp; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

test_hook_silent_on_docs_commit() {
	local ws="" out="" rc=0 problems=""
	local label="hook: docs-only commit stays silent (staged-pathspec filter)"

	ws=$(mktemp -d -t stamp_hook2.XXXXXX)
	build_hook_workspace "$ws"

	printf '%s\n' "docs only" >"$ws/README.md"
	git -C "$ws" add README.md
	out=$(run_in_ws "$ws" git commit -m "docs" 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="commit exit $rc (want 0); "
	if grep -q 'shellcheck' <<<"$out"; then
		problems+="hook woke up for an unrelated commit; "
	fi

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# #483 round 2: .shellcheckrc is a fingerprint input (it changes what
# the tool flags), so a commit changing only it must still fire the
# hook - the PR-time lint would catch a stale stamp, but the pre-commit
# benefit would be lost.
test_hook_fires_on_shellcheckrc_commit() {
	local ws="" out="" rc=0 problems=""
	local label="hook: .shellcheckrc-only commit fires the lint (#483 round 2)"

	ws=$(mktemp -d -t stamp_hook5.XXXXXX)
	build_hook_workspace "$ws"

	printf '%s\n' "disable=SC2086" >"$ws/.shellcheckrc"
	git -C "$ws" add .shellcheckrc
	out=$(run_in_ws "$ws" git commit -m "tighten lint config" 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="commit exit $rc (want 0); "
	if ! grep -q 'shellcheck' <<<"$out"; then
		problems+="hook stayed silent for a .shellcheckrc-only commit; "
	fi

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# The hook's fail-closed branch (#483 review round 3): with 'just'
# missing from PATH the hook must refuse the commit with its PATH
# hint, not silently pass or crash with a bare 127. The stripped PATH
# keeps git (the shim needs rev-parse and the staged-diff probe) but
# drops just; if just happens to still resolve there, skip rather
# than fail - the case only means something where the absence is
# real.
test_hook_missing_just_fails() {
	local ws="" out="" rc=0 problems=""
	local label="hook: missing 'just' on PATH fails the commit with a hint"

	ws=$(mktemp -d -t stamp_hook6.XXXXXX)
	build_hook_workspace "$ws"

	printf '%s\n' "# touch the lint inputs" >>"$ws/justfile"
	git -C "$ws" add justfile

	# git and just often share a directory (Homebrew), so stripping
	# directories is not enough to hide just: build a bin dir holding
	# only a git symlink, and keep the skip guard for the unlikely
	# machine where just still resolves under the fallback dirs
	mkdir -p "$ws/bin"
	ln -s "$(command -v git)" "$ws/bin/git"
	if PATH="$ws/bin:/usr/bin:/bin" command -v just >/dev/null 2>&1; then
		echo -e "${YELLOW}Skipping missing-just hook case ('just' resolves under the stripped PATH too)${NORMAL}"
		((skipped += 1))
		rm -rf "$ws"
		return 0
	fi

	out=$(cd "$ws" && PATH="$ws/bin:/usr/bin:/bin" \
		GIT_CEILING_DIRECTORIES="$ws" \
		GIT_CONFIG_GLOBAL=/dev/null \
		GIT_CONFIG_SYSTEM=/dev/null \
		.githooks/pre-commit 2>&1) || rc=$?
	[[ $rc -ne 0 ]] || problems+="hook passed with 'just' missing from PATH; "
	grep -q "not on PATH" <<<"$out" \
		|| problems+="PATH hint missing from the refusal; "
	grep -q -- '--no-verify' <<<"$out" \
		|| problems+="--no-verify bypass hint missing; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

test_hook_blocks_on_failure() {
	local ws="" out="" rc=0 problems="" commits_before=0 commits_after=0
	local label="hook: failing lint blocks the commit"

	ws=$(mktemp -d -t stamp_hook3.XXXXXX)
	build_hook_workspace "$ws"

	commits_before=$(git -C "$ws" rev-list --count HEAD)
	add_failing_recipe "$ws"
	git -C "$ws" add justfile
	out=$(run_in_ws "$ws" git commit -m "break the lint" 2>&1) || rc=$?
	[[ $rc -ne 0 ]] || problems+="commit succeeded despite a failing lint; "
	grep -q 'Issues found in' <<<"$out" \
		|| problems+="shellcheck failure did not surface in the hook output; "
	commits_after=$(git -C "$ws" rev-list --count HEAD)
	[[ "$commits_after" == "$commits_before" ]] \
		|| problems+="commit landed despite the hook failing; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

test_hook_skips_on_fresh_stamp() {
	local ws="" out="" rc=0 problems=""
	local label="hook: fresh stamp lets the hook's recipe invocation skip"

	ws=$(mktemp -d -t stamp_hook4.XXXXXX)
	build_hook_workspace "$ws"

	# change the lint inputs, then lint manually so the stamp covers
	# exactly the modified state about to be committed...
	printf '%s\n' "# ride the stamp" >>"$ws/justfile"
	out=$(run_in_ws "$ws" just shellcheck 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="setup lint exit $rc (want 0); "

	# ...then stage that state: the hook must fire (a staged diff
	# exists) but the recipe must skip on the stamp
	rc=0
	git -C "$ws" add justfile
	out=$(run_in_ws "$ws" git commit -m "already linted" 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="commit exit $rc (want 0); "
	grep -q 'is fresh) - skipping' <<<"$out" \
		|| problems+="hook did not ride the fresh stamp; "
	if grep -q 'Running shellcheck on bash scripts' <<<"$out"; then
		problems+="hook re-ran the full lint despite the fresh stamp; "
	fi

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

test_hooks_install_recipe() {
	local ws="" out="" rc=0 problems="" cfg=""
	local label="hooks_install / hooks_uninstall round-trip (real recipes)"

	ws=$(mktemp -d -t stamp_hooks.XXXXXX)
	mkdir -p "$ws/.just" "$ws/.githooks"
	cp "$HOOKS_JUST" "$ws/.just/"
	cp "$GH_PROCESS" "$ws/.just/"
	cp "$HOOK_SHIM" "$ws/.githooks/pre-commit"
	chmod +x "$ws/.githooks/pre-commit"
	printf '%s\n' "import '.just/hooks.just'" "import '.just/gh-process.just'" >"$ws/justfile"
	git -C "$ws" init -q

	out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="hooks_install exit $rc (want 0); "
	cfg=$(git -C "$ws" config --get core.hooksPath)
	[[ "$cfg" == ".githooks" ]] \
		|| problems+="core.hooksPath is '${cfg:-<unset>}' (want .githooks); "
	# the install routes through _ensure_cache_ignored so stamping is
	# safe from the start
	grep -qx '/\.cache' "$ws/.gitignore" \
		|| problems+="install left .cache unignored; "

	out=$(run_in_ws "$ws" just hooks_uninstall 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="hooks_uninstall exit $rc (want 0); "
	if git -C "$ws" config --get core.hooksPath &>/dev/null; then
		problems+="core.hooksPath survived uninstall; "
	fi

	# idempotent second uninstall: nothing left locally, exits 0
	rc=0
	out=$(run_in_ws "$ws" just hooks_uninstall 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="second hooks_uninstall exit $rc (want 0); "
	grep -q 'not set for this repo' <<<"$out" \
		|| problems+="missing: nothing-to-uninstall note; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# The Claude review of #483: core.hooksPath is a single value, and
# setting it silently disables a different setup - hooks_install must
# refuse rather than clobber, and must say when .git/hooks content
# will stop running instead of migrating it.
test_hooks_install_guards() {
	local ws="" out="" rc=0 problems="" cfg=""
	local label="hooks_install refuses to clobber another core.hooksPath, warns about .git/hooks"

	ws=$(mktemp -d -t stamp_guard.XXXXXX)
	mkdir -p "$ws/.just" "$ws/.githooks" "$ws/.git/hooks"
	cp "$HOOKS_JUST" "$ws/.just/"
	cp "$HOOK_SHIM" "$ws/.githooks/pre-commit"
	chmod +x "$ws/.githooks/pre-commit"
	printf '%s\n' "import '.just/hooks.just'" >"$ws/justfile"
	git -C "$ws" init -q

	# a different hooks setup is already configured: refuse, leave it
	# untouched
	git -C "$ws" config core.hooksPath .husky
	rc=0
	out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	[[ $rc -ne 0 ]] || problems+="install overwrote .husky without refusing; "
	cfg=$(git -C "$ws" config --get core.hooksPath)
	[[ "$cfg" == ".husky" ]] \
		|| problems+="refusal changed core.hooksPath to '${cfg:-<unset>}'; "

	# with no core.hooksPath but real hooks in .git/hooks, install
	# proceeds (that is the explicit ask) and warns that they stop
	# running instead of silently disabling them
	git -C "$ws" config --unset core.hooksPath
	printf '%s\n' "#!/usr/bin/env bash" >"$ws/.git/hooks/pre-push"
	chmod +x "$ws/.git/hooks/pre-push"
	rc=0
	out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="install exit $rc with .git/hooks present (want 0); "
	grep -q 'pre-push' <<<"$out" \
		|| problems+=".git/hooks takeover warning missing; "
	grep -q 'stop running' <<<"$out" \
		|| problems+="takeover warning wording missing; "

	# normalization (#483 round 2): './.githooks' is the same setup,
	# not a "different" one - install proceeds instead of refusing
	git -C "$ws" config core.hooksPath ./.githooks
	rc=0
	out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="install refused the './.githooks' form of the same setup (exit $rc); "
	cfg=$(git -C "$ws" config --local --get core.hooksPath)
	[[ "$cfg" == ".githooks" ]] \
		|| problems+="'./.githooks' not normalized to '.githooks' (got '${cfg:-<unset>}'); "

	# a GLOBAL hooksPath is overridden per-repo, not clobbered - the
	# install proceeds and notes the override while leaving the
	# global file untouched
	git -C "$ws" config --local --unset core.hooksPath
	local globalcfg="$ws/gitconfig-global"
	printf '%s\n' '[core]' 'hooksPath = ~/global-hooks' >"$globalcfg"
	cp "$globalcfg" "$ws/globalcfg.before"
	rc=0
	out=$(run_in_ws_global "$ws" "$globalcfg" just hooks_install 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="install exit $rc with a global hooksPath set (want 0); "
	grep -q 'overrides it here' <<<"$out" \
		|| problems+="global-override note missing; "
	cmp -s "$ws/globalcfg.before" "$globalcfg" \
		|| problems+="global git config was modified; "
	cfg=$(git -C "$ws" config --local --get core.hooksPath)
	[[ "$cfg" == ".githooks" ]] \
		|| problems+="local core.hooksPath not set against the global (got '${cfg:-<unset>}'); "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# #483 review round 5: hooks_uninstall must unset only what
# hooks_install installed. A repo-local core.hooksPath pointing at
# somebody else's setup (husky, lefthook) stays untouched, with a
# note saying how to remove it manually - the mirror of install's
# clobber refusal.
test_hooks_uninstall_leaves_foreign_setup() {
	local ws="" out="" rc=0 problems="" cfg=""
	local label="hooks_uninstall leaves a foreign repo-local hooksPath alone (#483 round 5)"

	ws=$(mktemp -d -t stamp_unforeign.XXXXXX)
	mkdir -p "$ws/.just" "$ws/.githooks"
	cp "$HOOKS_JUST" "$ws/.just/"
	cp "$HOOK_SHIM" "$ws/.githooks/pre-commit"
	chmod +x "$ws/.githooks/pre-commit"
	printf '%s\n' "import '.just/hooks.just'" >"$ws/justfile"
	git -C "$ws" init -q

	git -C "$ws" config core.hooksPath .husky
	out=$(run_in_ws "$ws" just hooks_uninstall 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="uninstall exit $rc on a foreign value (want 0); "
	cfg=$(git -C "$ws" config --local --get core.hooksPath)
	[[ "$cfg" == ".husky" ]] \
		|| problems+="foreign core.hooksPath was unset (got '${cfg:-<unset>}'); "
	grep -q 'leaving it alone' <<<"$out" \
		|| problems+="foreign-value note missing; "
	grep -q -- '--local --unset' <<<"$out" \
		|| problems+="manual-removal hint missing; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# #483 review round 5: a mid-read failure must not produce a partial
# fingerprint. An input that passes the -f test but fails to read
# (mode 000) makes stamp_fingerprint fail closed - warning, rc 1, no
# hash - so the callers fall back to a full lint. Skipped when the
# harness runs as root (root reads through mode 000).
test_fingerprint_fails_closed_on_unreadable_input() {
	local ws="" out="" rc=0 problems=""
	local label="fingerprint fails closed on an unreadable input (#483 round 5)"

	if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
		echo -e "${YELLOW}Skipping unreadable-input case (running as root)${NORMAL}"
		((skipped += 1))
		return 0
	fi

	ws=$(mktemp -d -t stamp_unread.XXXXXX)
	mkdir -p "$ws/.just"
	printf '%s\n' "hello:" "    #!/usr/bin/env bash" "    echo hi" >"$ws/justfile"
	printf '%s\n' "locked:" "    #!/usr/bin/env bash" "    echo locked" >"$ws/.just/locked.just"
	chmod 000 "$ws/.just/locked.just"

	# the fingerprint may print its warning to stderr; capture both
	out=$(cd "$ws" && stamp_fingerprint 2>&1) || rc=$?
	[[ $rc -ne 0 ]] || problems+="fingerprint succeeded despite an unreadable input; "
	grep -q 'could not read' <<<"$out" \
		|| problems+="missing: could-not-read warning (output: $out); "

	report_recipe_case "$label" "$problems" "$out"
	# rm only needs write on the directory, not read on the mode-000
	# file, so no permission repair is needed before cleanup
	rm -rf "$ws"
}

# The #483 round 2 crash: 'git config --unset' writes the local scope
# only, while the unqualified '--get' also reads global - a globally
# set hooksPath made hooks_uninstall exit 5 under set -e. The scoped
# probe must say "nothing to uninstall" cleanly and leave the global
# alone.
test_hooks_uninstall_global_only() {
	local ws="" out="" rc=0 problems=""
	local label="hooks_uninstall exits 0 with only a global hooksPath (scoped probe, #483 round 2)"

	ws=$(mktemp -d -t stamp_unglob.XXXXXX)
	mkdir -p "$ws/.just" "$ws/.githooks"
	cp "$HOOKS_JUST" "$ws/.just/"
	cp "$HOOK_SHIM" "$ws/.githooks/pre-commit"
	chmod +x "$ws/.githooks/pre-commit"
	printf '%s\n' "import '.just/hooks.just'" >"$ws/justfile"
	git -C "$ws" init -q

	local globalcfg="$ws/gitconfig-global"
	printf '%s\n' '[core]' 'hooksPath = ~/global-hooks' >"$globalcfg"
	cp "$globalcfg" "$ws/globalcfg.before"

	out=$(run_in_ws_global "$ws" "$globalcfg" just hooks_uninstall 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="uninstall exit $rc with only a global hooksPath (want 0); "
	grep -q 'not set for this repo' <<<"$out" \
		|| problems+="missing: nothing-to-uninstall note; "
	grep -q 'remains' <<<"$out" \
		|| problems+="global-remains note missing; "
	cmp -s "$ws/globalcfg.before" "$globalcfg" \
		|| problems+="global git config was modified; "
	if git -C "$ws" config --local --get core.hooksPath &>/dev/null; then
		problems+="uninstall created a local core.hooksPath; "
	fi

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------

main() {
	echo -e "${BLUE}Running shellcheck stamp tests...${NORMAL}"
	echo

	# the library is sourced for the library-mode section below; also
	# proves the file is syntactically clean bash. $STAMP_LIB is an
	# absolute path built at runtime, so the lint cannot follow it.
	# shellcheck disable=SC1090  # $STAMP_LIB is an absolute path computed from REPO_ROOT
	source "$STAMP_LIB"

	test_shellcheck_wiring
	test_prhook_wiring
	test_hook_shim
	test_hooks_module_wiring
	test_cleaned_files_sync

	if recipe_tools_available git && hasher_available; then
		test_fingerprint_behavior
		test_fingerprint_covers_lint_inputs
		test_fingerprint_covers_environment
		test_fingerprint_fails_closed_on_unreadable_input
		test_fingerprint_fails_closed_on_silent_hasher
		test_fingerprint_fails_closed_on_mktemp_failure
		test_fingerprint_leaves_no_lingering_trap
		test_stamp_lifecycle
		test_stamp_write_precomputed
		test_write_refuses_unignored
	else
		echo -e "${YELLOW}Skipping library-mode tests (need git and a sha256 hasher on PATH)${NORMAL}"
		((skipped += 1))
	fi

	if recipe_tools_available just git shellcheck && hasher_available; then
		test_recipe_stamp_lifecycle
		test_recipe_repotoml_presence_busts_stamp
		test_recipe_failure_never_stamps
		test_recipe_fresh_forces
		test_recipe_missing_lib_degrades
		test_recipe_unignored_cache
		test_hook_fires_on_justfile_commit
		test_hook_silent_on_docs_commit
		test_hook_fires_on_shellcheckrc_commit
		test_hook_missing_just_fails
		test_hook_blocks_on_failure
		test_hook_skips_on_fresh_stamp
		test_hooks_install_recipe
		test_hooks_install_guards
		test_hooks_uninstall_global_only
		test_hooks_uninstall_leaves_foreign_setup
	else
		echo -e "${YELLOW}Skipping recipe/hook-mode tests (need just, git, shellcheck, and a sha256 hasher on PATH)${NORMAL}"
		((skipped += 1))
	fi

	echo
	echo -e "Results: ${GREEN}$passed passed${NORMAL}, ${RED}$failed failed${NORMAL}, ${YELLOW}$skipped skipped${NORMAL}"

	if [[ $failed -gt 0 ]]; then
		exit 1
	fi
}

main "$@"
