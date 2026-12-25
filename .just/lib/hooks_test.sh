#!/usr/bin/env bash
# hooks_test.sh - hooks_install provisioning test suite (#493)
#
# Derived repos receive .just/hooks.just through update_from_template
# but never .githooks/ - the sync charter covers only the .just/ tree -
# so hooks_install used to fail in any repo that adopted the recipes
# without a template checkout, with "Re-checkout the repo" advice that
# could not work there (#493). The recipe now downloads the hook from
# template-repo when the file is missing, and verifies it first (#511):
# main is resolved to one commit SHA, the hook and .just/CHECKSUMS.json
# are both fetched at that SHA, and the hook must start with #! and
# match the manifest's current "hooks" checksum. An existing hook is
# never overwritten, but is compared with the manifest (an advisory).
#
# This suite drives the REAL `just hooks_install` recipe in scratch
# workspaces, with curl (and sleep, for the retry loop) intercepted
# through a PATH shim directory (the wait_for_copilot_test.sh precedent
# for gh/sleep), pinning:
#
#   - missing hook: verified download pinned to the resolved SHA,
#     chmod +x, core.hooksPath set, the checksum printed, and the
#     commit-it reminder (the file is untracked until committed)
#   - a failed download (curl exit 22): retried, a clean error, no
#     partial hook, no temp file, no dead "Re-checkout" advice
#   - an empty download body: refused, nothing installed
#   - a checksum mismatch, a non-script body, an unresolvable main,
#     and a manifest with no hooks entry: each refused (#511)
#   - the stale-hook advisory: current, older, and unknown hooks get
#     their verdicts, and a network failure is only a note (#511)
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

# The fake commit SHA the mock GitHub API resolves main to, and the
# hook bodies the mock manifest knows: OK_BODY is the current template
# version, OLD_BODY an older one
readonly FAKE_SHA="0123456789abcdef0123456789abcdef01234567"
readonly OK_BODY=$'#!/usr/bin/env bash\necho mock-hook-ran'
readonly OLD_BODY=$'#!/usr/bin/env bash\necho mock-hook-old'

sha256_of_text() {
	if command -v sha256sum &>/dev/null; then
		printf '%s\n' "$1" | sha256sum | awk '{print $1}'
	else
		printf '%s\n' "$1" | shasum -a 256 | awk '{print $1}'
	fi
}

# Write the mock curl (and a no-op sleep, so retry loops run instantly)
# into the workspace's shim directory. The mock dispatches on the URL:
# the GitHub API commit lookup answers with FAKE_SHA, */CHECKSUMS.json
# with the manifest below, */.githooks/pre-commit with the hook body.
# Modes:
#   ok        - everything verifies: the body is OK_BODY and the
#               manifest's is_latest hook checksum is its sha256
#   fail      - the hook fetch fails with a 404 (curl exit 22): not
#               retryable, so it is tried once
#   fail503   - the hook fetch fails with a 503: retried MAX_RETRIES times
#   empty     - the hook fetch succeeds with an empty body
#   badsum    - the manifest's current checksum is not the body's
#   html      - a non-empty HTML body whose checksum the manifest
#               lists, so only the #! check can refuse it
#   nosha     - the commit lookup answers with something not a SHA
#   netfail   - the commit lookup exits 6 (could not resolve host,
#               status 000): retried
#   hookless  - the manifest has no "hooks" key (an older manifest)
# Every invocation appends its URL to curl_calls so the tests can
# assert what was fetched, from where, and how often.
build_curl_shim() {
	local shim_dir="$1" mode="$2"
	local body="$OK_BODY" latest_sum="" old_sum=""

	mkdir -p "$shim_dir"
	printf '%s\n' "$mode" >"$shim_dir/mode"
	: >"$shim_dir/curl_calls"

	case "$mode" in
		html) body='<html><body>proxy login</body></html>' ;;
		empty) body="" ;;
	esac
	if [[ "$mode" == empty ]]; then
		: >"$shim_dir/hook_body"
	else
		printf '%s\n' "$body" >"$shim_dir/hook_body"
	fi
	latest_sum=$(sha256_of_text "$body")
	[[ "$mode" == badsum ]] && latest_sum=$(printf '0%.0s' {1..64})
	old_sum=$(sha256_of_text "$OLD_BODY")

	if [[ "$mode" == hookless ]]; then
		printf '%s\n' '{"schema_version": "1.0", "files": {}, "cleaned_files": []}' \
			>"$shim_dir/manifest.json"
	else
		cat >"$shim_dir/manifest.json" <<EOF
{"schema_version": "1.0", "files": {}, "hooks": {".githooks/pre-commit": {"versions": [
{"checksum": "$latest_sum", "version": "v99.2", "is_latest": true},
{"checksum": "$old_sum", "version": "v99.1", "is_latest": false}
]}}, "cleaned_files": []}
EOF
	fi

	cat >"$shim_dir/sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
	chmod +x "$shim_dir/sleep"

	cat >"$shim_dir/curl" <<EOF
#!/usr/bin/env bash
# mock curl for hooks_test: record the URL, answer by URL and mode
shim_dir="\${BASH_SOURCE[0]%/*}"
mode="\$(cat "\$shim_dir/mode")"
out=""
url=""
while [[ \$# -gt 0 ]]; do
	case "\$1" in
		-o) out="\$2"; shift 2; continue ;;
		-H)
			# record header files (curl -H @file), which is how the
			# recipe passes a token without putting it on the command line
			if [[ "\$2" == @* ]]; then
				cat "\${2#@}" >>"\$shim_dir/auth_headers"
			fi
			shift 2
			continue
			;;
		--max-time | -w) shift 2; continue ;;
		-*) shift; continue ;;
	esac
	url="\$1"
	shift
done
printf '%s\n' "\$url" >>"\$shim_dir/curl_calls"
if [[ -z "\$out" ]]; then
	echo "mock curl: no -o target given" >&2
	exit 64
fi
case "\$url" in
	https://api.github.com/repos/fini-net/template-repo/commits/main)
		case "\$mode" in
			netfail) printf '000'; echo "curl: (6) Could not resolve host" >&2; exit 6 ;;
			nosha) printf '%s\n' '<html>not a sha</html>' >"\$out" ;;
			*) printf '%s\n' "$FAKE_SHA" >"\$out" ;;
		esac
		;;
	*/.just/CHECKSUMS.json)
		cp "\$shim_dir/manifest.json" "\$out"
		;;
	*/.githooks/pre-commit)
		case "\$mode" in
			fail)
				printf '404'
				echo "curl: (22) The requested URL returned error: 404" >&2
				exit 22
				;;
			fail503)
				printf '503'
				echo "curl: (22) The requested URL returned error: 503" >&2
				exit 22
				;;
		esac
		cp "\$shim_dir/hook_body" "\$out"
		;;
	*)
		echo "mock curl: unexpected URL \$url" >&2
		exit 64
		;;
esac
printf '200'
exit 0
EOF
	chmod +x "$shim_dir/curl"
}

# Count recorded mock-curl invocations, optionally only those whose URL
# matches the grep -E pattern in $2. grep -c prints 0 and exits 1 when
# nothing matched, so the || true keeps an empty log readable under
# set -e (the reclean convention).
curl_call_count() {
	grep -cE "${2:-.}" "$1/shims/curl_calls" 2>/dev/null || true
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

# Shared refusal assertions: non-zero exit, the given error text,
# nothing installed, no temp file, core.hooksPath never set. Prints the
# problems found, for the caller to append (no namerefs: macOS ships
# bash 3.2).
assert_refused() {
	local ws="$1" rc="$2" out="$3" want="$4" _problems=""

	[[ $rc -ne 0 ]] || _problems+="install succeeded (want a refusal); "
	grep -qF -- "$want" <<<"$out" || _problems+="error '$want' missing; "
	if [[ -e "$ws/.githooks/pre-commit" ]]; then
		_problems+="a hook was installed despite the refusal; "
	fi
	if [[ -e "$ws/.githooks/pre-commit.download-tmp" ]]; then
		_problems+="the temp file survived the refusal; "
	fi
	if git -C "$ws" config --get core.hooksPath &>/dev/null; then
		_problems+="core.hooksPath was set despite the refusal; "
	fi
	printf '%s' "$_problems"
}

# Missing hook: the recipe resolves main to one commit, fetches the
# manifest and the hook from that commit, verifies the checksum, makes
# the hook executable, points core.hooksPath at it, prints the
# checksum, and reminds the user the file is untracked until committed
test_download_when_missing() {
	local ws="" out="" rc=0 problems="" cfg="" sum=""
	local label="missing hook: verified download pinned to one commit, installed, says to commit it"

	ws=$(mktemp -d -t hooks_dl.XXXXXX)
	new_hooks_ws "$ws" ok
	sum=$(sha256_of_text "$OK_BODY")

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
	grep -q 'downloaded .githooks/pre-commit - it matches the template manifest (template v99.2 at 0123456789ab)' <<<"$out" \
		|| problems+="verified-download notice (version, short SHA) missing; "
	grep -qF "sha256: $sum" <<<"$out" \
		|| problems+="installed checksum not printed; "
	grep -q 'git add .githooks/pre-commit' <<<"$out" \
		|| problems+="commit-it reminder missing; "
	[[ "$(curl_call_count "$ws")" -eq 3 ]] \
		|| problems+="expected 3 curl calls (sha, manifest, hook), got $(curl_call_count "$ws"); "
	[[ "$(curl_call_count "$ws" "/template-repo/$FAKE_SHA/(\.just/CHECKSUMS\.json|\.githooks/pre-commit)$")" -eq 2 ]] \
		|| problems+="the manifest and the hook were not both fetched at the resolved SHA; "
	if grep -q '/main/' "$ws/shims/curl_calls"; then
		problems+="a file was fetched from the moving main ref; "
	fi

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A failed hook download (a 404, which a retry cannot fix) must refuse
# cleanly on the first attempt: the error says what happened, nothing
# is installed, and the dead "Re-checkout the repo" advice is gone (#493)
test_download_failure_is_clean() {
	local ws="" out="" rc=0 problems=""
	local label="failed download (404): tried once, clean error, no partial hook, no dead advice"

	ws=$(mktemp -d -t hooks_fail.XXXXXX)
	new_hooks_ws "$ws" fail

	out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	problems+=$(assert_refused "$ws" "$rc" "$out" "could not download .githooks/pre-commit")
	grep -q 'Check connectivity and retry' <<<"$out" \
		|| problems+="connectivity advice missing from a network refusal; "
	if grep -q 'Re-checkout' <<<"$out"; then
		problems+="dead 'Re-checkout' advice still printed; "
	fi
	grep -q 'curl: (22)' <<<"$out" \
		|| problems+="curl's own failure reason was hidden; "
	[[ "$(curl_call_count "$ws" '\.githooks/pre-commit$')" -eq 1 ]] \
		|| problems+="a 404 was retried: expected 1 hook fetch, got $(curl_call_count "$ws" '\.githooks/pre-commit$'); "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A transient server error (503) is retried up to MAX_RETRIES before
# the refusal, unlike the 404 above (#522 review)
test_transient_failure_retried() {
	local ws="" out="" rc=0 problems=""
	local label="transient 503: retried MAX_RETRIES times, then refused"

	ws=$(mktemp -d -t hooks_503.XXXXXX)
	new_hooks_ws "$ws" fail503

	out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	problems+=$(assert_refused "$ws" "$rc" "$out" "could not download .githooks/pre-commit")
	[[ "$(curl_call_count "$ws" '\.githooks/pre-commit$')" -eq 3 ]] \
		|| problems+="expected 3 hook fetch attempts (MAX_RETRIES), got $(curl_call_count "$ws" '\.githooks/pre-commit$'); "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A GH_TOKEN or GITHUB_TOKEN in the environment is sent to the GitHub
# API (60 unauthenticated requests an hour per IP is easy to exhaust on
# shared runners) through a header file, never as a command-line
# argument, and never to raw.githubusercontent.com (#522 review)
test_token_sent_to_api_only() {
	local ws="" out="" rc=0 problems=""
	local label="GITHUB_TOKEN: sent to the API through a header file, not on the command line"

	ws=$(mktemp -d -t hooks_token.XXXXXX)
	new_hooks_ws "$ws" ok

	out=$(GH_TOKEN="" GITHUB_TOKEN=fake-token-123 run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="install exit $rc (want 0); "
	grep -qxF 'Authorization: Bearer fake-token-123' "$ws/shims/auth_headers" 2>/dev/null \
		|| problems+="the API call carried no Authorization header file; "
	[[ "$(grep -c . "$ws/shims/auth_headers" 2>/dev/null || true)" -eq 1 ]] \
		|| problems+="the token went to more than the one API call; "
	if grep -q 'fake-token-123' <<<"$out"; then
		problems+="the token was printed; "
	fi
	if grep -rq 'fake-token-123' "$HOOKS_JUST"; then
		problems+="hooks.just has a token baked in (test sanity); "
	fi

	# no token in the environment: no header file at all
	rm -rf "$ws"
	ws=$(mktemp -d -t hooks_notoken.XXXXXX)
	new_hooks_ws "$ws" ok
	rc=0
	out=$(GH_TOKEN="" GITHUB_TOKEN="" run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="tokenless install exit $rc (want 0); "
	if [[ -s "$ws/shims/auth_headers" ]]; then
		problems+="an Authorization header was sent with no token set; "
	fi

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
	problems+=$(assert_refused "$ws" "$rc" "$out" "the download is empty")

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A hook whose checksum is not the manifest's current entry is refused,
# with both checksums printed (#511)
test_checksum_mismatch_refused() {
	local ws="" out="" rc=0 problems=""
	local label="checksum mismatch: refused, expected and actual printed"

	ws=$(mktemp -d -t hooks_badsum.XXXXXX)
	new_hooks_ws "$ws" badsum

	out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	problems+=$(assert_refused "$ws" "$rc" "$out" "does not match the CHECKSUMS.json manifest")
	if grep -q 'Check connectivity' <<<"$out"; then
		problems+="a retry-will-fix-it hint printed for a refusal a retry cannot fix; "
	fi
	grep -q 'do not install it by hand' <<<"$out" \
		|| problems+="tamper advice missing; "
	grep -q 'expected: 0000000000' <<<"$out" || problems+="expected checksum not printed; "
	grep -qF "actual:   $(sha256_of_text "$OK_BODY")" <<<"$out" \
		|| problems+="actual checksum not printed; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A non-empty body that is not a script (an HTML or proxy page that got
# past curl -f) is refused by the #! check even when the manifest lists
# its checksum, so it never becomes an executable hook (#511)
test_non_script_body_refused() {
	local ws="" out="" rc=0 problems=""
	local label="non-script body: refused by the #! check"

	ws=$(mktemp -d -t hooks_html.XXXXXX)
	new_hooks_ws "$ws" html

	out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	problems+=$(assert_refused "$ws" "$rc" "$out" "it does not start with #!")
	if grep -q 'Check connectivity' <<<"$out"; then
		problems+="a retry-will-fix-it hint printed for a refusal a retry cannot fix; "
	fi
	grep -q 'proxy or captive portal' <<<"$out" \
		|| problems+="proxy advice missing; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A commit lookup that answers with something other than a 40-hex SHA,
# or fails outright, refuses before anything else is fetched
test_unresolvable_sha_refused() {
	local ws="" out="" rc=0 problems="" mode=""
	local label="unresolvable main (bad answer, network failure): refused, nothing else fetched"

	for mode in nosha netfail; do
		rc=0
		ws=$(mktemp -d -t "hooks_$mode.XXXXXX")
		new_hooks_ws "$ws" "$mode"

		out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
		problems+=$(assert_refused "$ws" "$rc" "$out" "could not resolve template-repo main")
		[[ "$(curl_call_count "$ws" 'raw\.githubusercontent')" -eq 0 ]] \
			|| problems+="$mode: fetched files without a resolved SHA; "
		rm -rf "$ws"
	done

	report_recipe_case "$label" "$problems" "$out"
}

# A manifest without a "hooks" section (one minted before #511) gives
# nothing to verify against, so the download is refused - never
# installed unverified
test_hookless_manifest_refused() {
	local ws="" out="" rc=0 problems=""
	local label="manifest with no hooks entry: refused, never installed unverified"

	ws=$(mktemp -d -t hooks_nohooks.XXXXXX)
	new_hooks_ws "$ws" hookless

	out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	problems+=$(assert_refused "$ws" "$rc" "$out" "lists no current checksum")
	if grep -q 'Check connectivity' <<<"$out"; then
		problems+="a retry-will-fix-it hint printed for a refusal a retry cannot fix; "
	fi
	grep -q 'predates hook verification' <<<"$out" \
		|| problems+="old-manifest advice missing; "
	[[ "$(curl_call_count "$ws" '\.githooks/pre-commit$')" -eq 0 ]] \
		|| problems+="fetched the hook with nothing to verify it against; "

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
# overwritten and the hook itself is never downloaded (the same holds
# once the bit is set). The stale-hook advisory still reads the
# manifest, which is the only fetch allowed here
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
	[[ "$(curl_call_count "$ws" '\.githooks/pre-commit$')" -eq 0 ]] \
		|| problems+="downloaded the hook even though it existed; "

	# second run with the bit now set: still no hook fetch, still exit 0
	rc=0
	out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="second install exit $rc (want 0); "
	[[ "$(curl_call_count "$ws" '\.githooks/pre-commit$')" -eq 0 ]] \
		|| problems+="downloaded the hook on a re-run over an installed hook; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# Stale-hook advisory (#511): an existing hook is compared with the
# manifest and the verdict printed, but the file and the exit code
# never change. $1 label, $2 curl mode, $3 local hook body, $4 the
# text the verdict must contain, $5 text that must NOT appear (or "")
run_advisory_case() {
	local label="$1" mode="$2" body="$3" want="$4" unwanted="$5"
	local ws="" out="" rc=0 problems="" before="" after=""

	ws=$(mktemp -d -t hooks_adv.XXXXXX)
	mkdir -p "$ws/.githooks"
	printf '%s\n' "$body" >"$ws/.githooks/pre-commit"
	chmod +x "$ws/.githooks/pre-commit"
	before=$(sha256_of_text "$body")
	new_hooks_ws "$ws" "$mode"

	out=$(run_in_ws "$ws" just hooks_install 2>&1) || rc=$?
	[[ $rc -eq 0 ]] || problems+="install exit $rc (want 0 - the advisory never fails); "
	grep -qF -- "$want" <<<"$out" || problems+="verdict '$want' missing; "
	if [[ -n "$unwanted" ]] && grep -qF -- "$unwanted" <<<"$out"; then
		problems+="unexpected '$unwanted' in the output; "
	fi
	after=$(sha256_of_text "$(cat "$ws/.githooks/pre-commit")")
	[[ "$before" == "$after" ]] || problems+="the advisory changed the hook file; "
	[[ "$(curl_call_count "$ws" '\.githooks/pre-commit$')" -eq 0 ]] \
		|| problems+="the advisory downloaded the hook; "
	[[ "$(git -C "$ws" config --get core.hooksPath || true)" == ".githooks" ]] \
		|| problems+="core.hooksPath not set; "

	report_recipe_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

test_stale_hook_advisory() {
	run_advisory_case "advisory: current hook is confirmed, no warning" \
		ok "$OK_BODY" "matches the current template version" "Note:"
	run_advisory_case "advisory: older hook named with its version" \
		ok "$OLD_BODY" "is an older template version (v99.1)" ""
	run_advisory_case "advisory: unknown hook reported as locally modified, left as is" \
		ok $'#!/usr/bin/env bash\necho my-own-hook' "matches no template version (locally modified or unknown)" ""
	run_advisory_case "advisory: network failure is a note, install still succeeds" \
		netfail "$OK_BODY" "could not check .githooks/pre-commit against the template manifest" ""
	run_advisory_case "advisory: hookless manifest is a note, install still succeeds" \
		hookless "$OK_BODY" "the manifest lists no current hook checksum" ""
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
# The patterns below name shell variables literally, as hooks.just
# spells them, so single quotes are the point
# shellcheck disable=SC2016
test_provisioning_wiring() {
	local problems="" label="provisioning wiring: curl guard, pinned URL, verification, cleanup listing"

	grep -q 'command -v curl' "$HOOKS_JUST" \
		|| problems+="missing-curl guard not found in hooks.just; "
	grep -qF 'https://raw.githubusercontent.com/$TEMPLATE_REPO/$TEMPLATE_SHA' "$HOOKS_JUST" \
		|| problems+="SHA-pinned template URL not found in hooks.just; "
	if grep -q 'template-repo/main' "$HOOKS_JUST"; then
		problems+="hooks.just still fetches from the moving main ref; "
	fi
	grep -qF 'RAW_URL/$HOOK_PATH' "$HOOKS_JUST" \
		|| problems+="the fetch line no longer names the hook path; "
	grep -q -- '--max-time' "$HOOKS_JUST" \
		|| problems+="curl --max-time missing from hooks.just; "
	grep -qF 'head -c 2' "$HOOKS_JUST" \
		|| problems+="#! check missing from hooks.just; "
	grep -qF '.hooks[$p]' "$HOOKS_JUST" \
		|| problems+="manifest hooks lookup missing from hooks.just; "
	grep -qF "git ls-files '.githooks/*'" "$GENERATOR" \
		|| problems+="generate_checksums.sh no longer emits the hooks section; "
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
		test_transient_failure_retried
		test_token_sent_to_api_only
		test_checksum_mismatch_refused
		test_non_script_body_refused
		test_unresolvable_sha_refused
		test_hookless_manifest_refused
		test_stale_hook_advisory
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
