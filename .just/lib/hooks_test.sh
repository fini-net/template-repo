#!/usr/bin/env bash
# hooks_test.sh - hooks_install provisioning test suite (#493)
#
# Derived repos receive .just/hooks.just through update_from_template
# but never .githooks/ - the sync charter covers only the .just/ tree -
# so hooks_install used to fail in any repo that adopted the recipes
# without a template checkout, with "Re-checkout the repo" advice that
# could not work there (#493). The recipe now downloads the hook from
# template-repo main when the file is missing.
#
# This suite drives the REAL `just hooks_install` recipe in scratch
# workspaces, with curl intercepted through a PATH shim directory (the
# wait_for_copilot_test.sh precedent for gh/sleep), pinning:
#
#   - missing hook: download, chmod +x, core.hooksPath set, and the
#     commit-it reminder (the file is untracked until committed)
#   - a failed download (curl exit 22): a clean error, no partial
#     hook, no temp file, no dead "Re-checkout" advice
#   - an empty download body: refused, nothing installed
#   - a directory at the hook path: named explicitly, no fetch
#   - present but not executable: chmod +x only, local content kept
#   - a foreign repo-local core.hooksPath: the refusal fires before
#     any fetch
#   - the curl-missing guard: a source assertion, because driving it
#     would need a curl-less PATH and no portable way exists to hide
#     /usr/bin/curl from command -v
#
# Mirrors shellcheck_stamp_test.sh: tool-gated sections skip rather
# than fail when just/git are missing outside CI.
set -euo pipefail

# Color codes
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly NORMAL='\033[0m'

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
readonly REPO_ROOT
readonly HOOKS_JUST="$REPO_ROOT/.just/hooks.just"
readonly GH_PROCESS="$REPO_ROOT/.just/gh-process.just"
readonly GENERATOR="$REPO_ROOT/.just/lib/generate_checksums.sh"
readonly CLEAN_TEMPLATE="$REPO_ROOT/.just/clean-template.just"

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

# Run a command inside a workspace with repo discovery pinned there,
# the user's global/system git config disabled, and the workspace's
# shim directory first on PATH so the mock curl shadows the real one.
run_in_ws() {
	local ws="$1"
	shift

	(
		cd "$ws" || exit 1
		PATH="$ws/shims:$PATH" \
		GIT_CEILING_DIRECTORIES="$ws" \
		GIT_CONFIG_GLOBAL=/dev/null \
		GIT_CONFIG_SYSTEM=/dev/null \
			"$@"
	)
}

# Write the mock curl into the workspace's shim directory. Modes:
#   ok    - write a minimal hook body to the -o target
#   fail  - exit 22 (curl's HTTP-error status) without creating it
#   empty - create the -o target but leave it empty
# Every invocation appends one line to curl_calls so the tests can
# assert the recipe never fetched when it should not have.
build_curl_shim() {
	local shim_dir="$1" mode="$2"

	mkdir -p "$shim_dir"
	printf '%s\n' "$mode" >"$shim_dir/mode"
	: >"$shim_dir/curl_calls"
	cat >"$shim_dir/curl" <<'EOF'
#!/usr/bin/env bash
# mock curl for hooks_test: record the call, honor the mode file
shim_dir="${BASH_SOURCE[0]%/*}"
printf 'called\n' >>"$shim_dir/curl_calls"
mode="$(cat "$shim_dir/mode")"
out=""
while [[ $# -gt 0 ]]; do
	if [[ "$1" == "-o" ]]; then
		out="$2"
		shift 2
		continue
	fi
	shift
done
if [[ -z "$out" ]]; then
	echo "mock curl: no -o target given" >&2
	exit 64
fi
case "$mode" in
	fail)
		exit 22
		;;
	empty)
		: >"$out"
		exit 0
		;;
	*)
		printf '%s\n' '#!/usr/bin/env bash' 'echo mock-hook-ran' >"$out"
		exit 0
		;;
esac
EOF
	chmod +x "$shim_dir/curl"
}

# Count recorded mock-curl invocations. grep -c prints 0 and exits 1
# when nothing matched, so the || true keeps an empty log readable
# under set -e (the reclean convention).
curl_call_count() {
	grep -c . "$1/shims/curl_calls" 2>/dev/null || true
}

# Build one workspace: the real hooks.just and gh-process.just (the
# install recipe routes through its _ensure_cache_ignored guard), a
# justfile importing both, a fresh git repo, and the mode's curl shim.
new_hooks_ws() {
	local ws="$1" mode="$2"

	mkdir -p "$ws/.just" "$ws/shims"
	cp "$HOOKS_JUST" "$ws/.just/"
	cp "$GH_PROCESS" "$ws/.just/"
	printf '%s\n' "import '.just/hooks.just'" "import '.just/gh-process.just'" >"$ws/justfile"
	git -C "$ws" init -q
	build_curl_shim "$ws/shims" "$mode"
}

# Missing hook: the recipe must download from the mock, make the hook
# executable, point core.hooksPath at it, and remind the user the file
# is untracked until committed (.githooks/ is created by this very
# download in a derived repo)
test_download_when_missing() {
	local ws="" out="" rc=0 problems="" cfg=""
	local label="missing hook: downloads, chmods, installs, and says to commit it"

	ws=$(mktemp -d -t hooks_dl.XXXXXX)
	new_hooks_ws "$ws" ok

	out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="install exit $rc (want 0); "
	[[ -f "$ws/.githooks/pre-commit" ]] \
		|| problems+=".githooks/pre-commit missing after install; "
	[[ -x "$ws/.githooks/pre-commit" ]] \
		|| problems+="downloaded hook is not executable; "
	grep -q mock-hook-ran "$ws/.githooks/pre-commit" \
		|| problems+="downloaded hook does not carry the fetched body; "
	if [[ -e "$ws/.githooks/pre-commit.download-tmp" ]]; then
		problems+="temp file survived a successful download; "
	fi
	cfg=$(git -C "$ws" config --get core.hooksPath || true)
	[[ "$cfg" == ".githooks" ]] \
		|| problems+="core.hooksPath is '${cfg:-<unset>}' (want .githooks); "
	grep -q 'downloaded .githooks/pre-commit' <<<"$out" \
		|| problems+="download notice missing; "
	grep -q 'git add .githooks/pre-commit' <<<"$out" \
		|| problems+="commit-it reminder missing; "
	[[ "$(curl_call_count "$ws")" -eq 1 ]] \
		|| problems+="expected exactly one curl call, got $(curl_call_count "$ws"); "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A failed download must refuse cleanly: the error says what happened,
# nothing is installed, no temp file lingers, core.hooksPath is never
# set, and the dead "Re-checkout the repo" advice is gone (#493)
test_download_failure_is_clean() {
	local ws="" out="" rc=0 problems=""
	local label="failed download: clean error, no partial hook, no dead advice"

	ws=$(mktemp -d -t hooks_fail.XXXXXX)
	new_hooks_ws "$ws" fail

	out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	[[ $rc -ne 0 ]] || problems+="install succeeded despite a failed download; "
	grep -q 'could not download' <<<"$out" \
		|| problems+="download-failure error missing; "
	if grep -q 'Re-checkout' <<<"$out"; then
		problems+="dead 'Re-checkout' advice still printed; "
	fi
	if [[ -e "$ws/.githooks/pre-commit" ]]; then
		problems+="a partial hook was left behind; "
	fi
	if [[ -e "$ws/.githooks/pre-commit.download-tmp" ]]; then
		problems+="the temp file survived a failed download; "
	fi
	if git -C "$ws" config --get core.hooksPath &>/dev/null; then
		problems+="core.hooksPath was set despite the refusal; "
	fi
	[[ "$(curl_call_count "$ws")" -eq 1 ]] \
		|| problems+="expected exactly one curl call, got $(curl_call_count "$ws"); "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# An empty download body must not become an empty executable hook that
# silently runs nothing on every commit
test_empty_download_refused() {
	local ws="" out="" rc=0 problems=""
	local label="empty download body: refused, nothing installed"

	ws=$(mktemp -d -t hooks_empty.XXXXXX)
	new_hooks_ws "$ws" empty

	out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	[[ $rc -ne 0 ]] || problems+="install succeeded despite an empty download; "
	grep -q 'could not download' <<<"$out" \
		|| problems+="download-failure error missing; "
	if [[ -e "$ws/.githooks/pre-commit" ]]; then
		problems+="an empty hook was left behind; "
	fi
	if [[ -e "$ws/.githooks/pre-commit.download-tmp" ]]; then
		problems+="the temp file survived the refusal; "
	fi

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A directory at the hook path is named explicitly - core.hooksPath
# would otherwise point at it and the hook would silently never run -
# and no fetch happens
test_directory_at_hook_path() {
	local ws="" out="" rc=0 problems=""
	local label="directory at the hook path: named explicitly, never fetched"

	ws=$(mktemp -d -t hooks_dir.XXXXXX)
	mkdir -p "$ws/.githooks/pre-commit"
	new_hooks_ws "$ws" ok

	out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	[[ $rc -ne 0 ]] || problems+="install succeeded with a directory at the hook path; "
	grep -q 'is a directory' <<<"$out" \
		|| problems+="directory error missing; "
	[[ "$(curl_call_count "$ws")" -eq 0 ]] \
		|| problems+="fetched despite the directory refusal; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# Present but not executable: chmod +x only - the local file is never
# overwritten, and no download happens (the same holds once the bit is
# set: a shipped hook never triggers a fetch)
test_present_not_exec_chmods_only() {
	local ws="" out="" rc=0 problems=""
	local label="present but not executable: chmod only, local content kept"

	ws=$(mktemp -d -t hooks_chmod.XXXXXX)
	mkdir -p "$ws/.githooks"
	printf '%s\n' '#!/usr/bin/env bash' 'echo local-hook' >"$ws/.githooks/pre-commit"
	chmod 644 "$ws/.githooks/pre-commit"
	new_hooks_ws "$ws" ok

	out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="install exit $rc (want 0); "
	[[ -x "$ws/.githooks/pre-commit" ]] \
		|| problems+="executable bit not fixed; "
	grep -q 'echo local-hook' "$ws/.githooks/pre-commit" \
		|| problems+="local hook content was overwritten; "
	grep -q 'chmod +x .githooks/pre-commit' <<<"$out" \
		|| problems+="chmod notice missing; "
	[[ "$(curl_call_count "$ws")" -eq 0 ]] \
		|| problems+="fetched even though the hook existed; "

	# second run with the bit now set: still no fetch, still exit 0
	rc=0
	out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="second install exit $rc (want 0); "
	[[ "$(curl_call_count "$ws")" -eq 0 ]] \
		|| problems+="fetched on a re-run over an installed hook; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A foreign repo-local core.hooksPath refuses before any fetch: the
# clobber guard runs ahead of the provisioning step, so nothing is
# downloaded into a repo the recipe is about to refuse anyway
test_foreign_hooks_path_never_fetches() {
	local ws="" out="" rc=0 problems="" cfg=""
	local label="foreign core.hooksPath: refusal fires before any fetch"

	ws=$(mktemp -d -t hooks_foreign.XXXXXX)
	new_hooks_ws "$ws" ok
	git -C "$ws" config core.hooksPath .husky

	out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	[[ $rc -ne 0 ]] || problems+="install clobbered .husky without refusing; "
	cfg=$(git -C "$ws" config --get core.hooksPath || true)
	[[ "$cfg" == ".husky" ]] \
		|| problems+="refusal changed core.hooksPath to '${cfg:-<unset>}'; "
	[[ "$(curl_call_count "$ws")" -eq 0 ]] \
		|| problems+="fetched despite the clobber refusal; "
	if [[ -e "$ws/.githooks/pre-commit" ]]; then
		problems+="fetched into a repo the guard refused; "
	fi

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# Source assertions for what cannot be driven: the curl-missing guard
# (driving it would need a curl-less PATH), the template hook URL, the
# removed dead advice, and this suite's own CLEANED_FILES/clean_template
# listing - the static mirror of the #381 drift guard that the stamp
# suite keeps for its own file
test_provisioning_wiring() {
	local problems="" label="provisioning wiring: curl guard, template URL, cleanup listing"

	grep -q 'command -v curl' "$HOOKS_JUST" \
		|| problems+="missing-curl guard not found in hooks.just; "
	grep -qF 'https://raw.githubusercontent.com/fini-net/template-repo/main' "$HOOKS_JUST" \
		|| problems+="template hook URL not found in hooks.just; "
	grep -q 'TEMPLATE_URL/.githooks/pre-commit' "$HOOKS_JUST" \
		|| problems+="the fetch line no longer names the hook path; "
	if grep -q 'Re-checkout' "$HOOKS_JUST"; then
		problems+="dead 'Re-checkout' advice still in hooks.just; "
	fi
	grep -q '"\.just/lib/hooks_test\.sh"' "$GENERATOR" \
		|| problems+="CLEANED_FILES entry missing; "
	grep -q 'hooks_test\.sh' "$CLEAN_TEMPLATE" \
		|| problems+="clean_template removal block missing; "

	report_recipe_case "$label" "$problems" "grep on hooks.just, generate_checksums.sh, clean-template.just"
}

# main
main() {
	echo -e "${BLUE}Running hooks_install provisioning tests...${NORMAL}"
	echo

	test_provisioning_wiring

	if recipe_tools_available just git; then
		test_download_when_missing
		test_download_failure_is_clean
		test_empty_download_refused
		test_directory_at_hook_path
		test_present_not_exec_chmods_only
		test_foreign_hooks_path_never_fetches
	else
		if [[ "${CI:-}" == "true" ]]; then
			echo -e "${RED}✗${NORMAL} just/git missing in CI - provisioning cases cannot run"
			((failed += 1))
		else
			echo -e "${YELLOW}!${NORMAL} just/git not installed, provisioning cases skipped"
			((skipped += 1))
		fi
	fi

	echo
	echo -e "Results: ${GREEN}$passed passed${NORMAL}, ${RED}$failed failed${NORMAL}, ${YELLOW}$skipped skipped${NORMAL}"

	if [[ $failed -gt 0 ]]; then
		exit 1
	fi
}

main "$@"
