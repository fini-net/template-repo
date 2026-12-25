#!/usr/bin/env bash
# Test suite for tracked_file_bytes.sh, the byte-stability guard the
# Checksums Verification workflow runs (#498, #513).
#
# Every fixture is written at runtime with printf into a scratch repo,
# next to a manifest listing it, so no file with trailing blanks or a
# missing newline is ever committed (editorconfig-checker and the
# pre-commit fixers would trip over it). Each case runs the real script
# and checks its exit code and findings:
#
#   - clean and empty files pass
#   - trailing whitespace (space, tab) is reported with line numbers
#   - a missing final newline and a blank last line are reported
#   - a lone-newline file is flagged (end-of-file-fixer empties it)
#   - a CRLF file is flagged as trailing whitespace, and says why
#   - a whitespace-only last line with no newline gets one finding
#     per hook
#   - a file under the manifest's .hooks object is checked too
#   - a manifest entry missing from disk is a finding, not a crash
#   - usage errors and a missing manifest exit 2
#   - GITHUB_ACTIONS=true switches findings to ::error annotations
set -euo pipefail

# Color codes
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly NORMAL='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly SCRIPT_DIR
readonly CHECKER="$SCRIPT_DIR/tracked_file_bytes.sh"

passed=0
failed=0

pass() {
	echo -e "${GREEN}✓${NORMAL} $1"
	((passed += 1))
}

fail() {
	echo -e "${RED}✗${NORMAL} $1"
	shift
	local reason
	for reason in "$@"; do
		echo "    $reason"
	done
	((failed += 1))
}

if ! command -v jq &>/dev/null; then
	echo -e "${YELLOW}!${NORMAL} jq not installed - tracked_file_bytes tests skipped"
	if [[ "${CI:-}" == "true" ]]; then
		exit 1
	fi
	exit 0
fi

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT

# new_case NAME: a fresh scratch repo; files are added with put
new_case() {
	ws="$root/$1"
	mkdir -p "$ws"
	files_json="{}"
	hooks_json="{}"
}

# put PATH FORMAT [ARGS...]: write a file with printf and list it
# under .files
put() {
	local path="$1"
	shift
	mkdir -p "$(dirname "$ws/$path")"
	# shellcheck disable=SC2059  # the format is the fixture
	printf "$@" >"$ws/$path"
	files_json=$(jq -c --arg p "$path" '. + {($p): {}}' <<<"$files_json")
}

# put_hook PATH FORMAT [ARGS...]: like put, listed under .hooks
put_hook() {
	local path="$1"
	shift
	mkdir -p "$(dirname "$ws/$path")"
	# shellcheck disable=SC2059  # the format is the fixture
	printf "$@" >"$ws/$path"
	hooks_json=$(jq -c --arg p "$path" '. + {($p): {}}' <<<"$hooks_json")
}

# list_only PATH: a manifest entry with no file on disk
list_only() {
	files_json=$(jq -c --arg p "$1" '. + {($p): {}}' <<<"$files_json")
}

# check [ENV...]: run the checker in the case's repo; sets rc and out
check() {
	jq -n --argjson f "$files_json" --argjson h "$hooks_json" \
		'{files: $f, hooks: $h}' >"$ws/manifest.json"
	rc=0
	out=$(cd "$ws" && env -u GITHUB_ACTIONS "$@" "$CHECKER" manifest.json 2>&1) || rc=$?
}

reasons=()
want_rc() {
	[[ "$rc" -eq "$1" ]] || reasons+=("exit $rc, want $1")
}
want_out() {
	grep -qF -- "$1" <<<"$out" || reasons+=("output lacks: $1")
}
want_no_out() {
	! grep -qF -- "$1" <<<"$out" || reasons+=("output should not contain: $1")
}
want_count() {
	local n
	n=$(grep -cF -- "$1" <<<"$out" || true)
	[[ "$n" -eq "$2" ]] || reasons+=("'$1' appears $n time(s), want $2")
}
report() {
	if [[ ${#reasons[@]} -eq 0 ]]; then
		pass "$1"
	else
		fail "$1" "${reasons[@]}" "output was:" "$out"
	fi
	reasons=()
}

echo -e "${BLUE}tracked_file_bytes.sh${NORMAL}"

new_case clean
put "a.sh" '#!/usr/bin/env bash\necho hi\n'
put "empty.just" ''
check
want_rc 0
want_out "All 2 tracked files are byte-stable under pre-commit fixers"
report "clean and empty files pass"

new_case trailing
put "a.sh" 'one\ntwo \nthree\nfour\t\n'
check
want_rc 1
want_out "a.sh: Lines end in whitespace (line(s): 2 4)"
want_out "1 tracked file(s) would be rewritten by pre-commit fixers"
report "trailing space and tab are reported with line numbers"

new_case no_newline
put "a.sh" 'one\ntwo'
check
want_rc 1
want_out "a.sh: No newline at end of file"
want_no_out "Blank line at end of file"
report "a missing final newline is reported"

new_case blank_last
put "a.sh" 'one\n\n'
check
want_rc 1
want_out "a.sh: Blank line at end of file"
want_no_out "No newline at end of file"
report "a blank last line is reported"

new_case lone_newline
put "a.sh" '\n'
check
want_rc 1
want_out "a.sh: File is a lone newline — an end-of-file-fixer hook would empty this file"
want_no_out "Blank line at end of file"
report "a lone-newline file is flagged"

new_case two_newlines
put "a.sh" '\n\n'
check
want_rc 1
want_out "a.sh: Blank line at end of file"
want_no_out "lone newline"
report "a file of two newlines is a blank last line, not a lone newline"

new_case crlf
put "a.sh" 'one\r\ntwo\r\n'
check
want_rc 1
want_out "a.sh: Lines end in whitespace (line(s): 1 2)"
want_out "a CR counts, so CRLF line endings fail every line"
report "a CRLF file is flagged as trailing whitespace and says why"

new_case ws_last_no_newline
put "a.sh" 'one\n  '
check
want_rc 1
want_out "a.sh: Lines end in whitespace (line(s): 2)"
want_out "a.sh: No newline at end of file"
want_out "1 tracked file(s) would be rewritten"
report "a whitespace-only last line with no newline: one finding per hook, one file"

new_case hooks
put "a.sh" 'fine\n'
put_hook ".githooks/pre-commit" '#!/bin/sh\nexit 0 \n'
check
want_rc 1
want_out ".githooks/pre-commit: Lines end in whitespace (line(s): 2)"
want_no_out "a.sh:"
report "files under .hooks are checked too"

new_case missing
put "a.sh" 'fine\n'
list_only "gone.sh"
check
want_rc 1
want_out "gone.sh: Tracked file is missing"
want_out "1 tracked file(s) would be rewritten"
report "a manifest entry missing from disk is a finding"

new_case multiple
put "a.sh" 'one \n'
put "b.sh" 'two'
put "c.sh" 'fine\n'
check
want_rc 1
want_out "2 tracked file(s) would be rewritten"
report "the failure count is per file"

new_case annotations
put "a.sh" 'one \n'
check GITHUB_ACTIONS=true
want_rc 1
want_out "::error file=a.sh::Lines end in whitespace"
want_out "::error::1 tracked file(s) would be rewritten by pre-commit fixers"
want_out "::notice::Strip trailing whitespace"
report "GITHUB_ACTIONS=true prints annotations"

new_case annotation_escaping
put "100%,a:b.sh" 'one \n'
check GITHUB_ACTIONS=true
want_rc 1
want_out "::error file=100%25%2Ca%3Ab.sh::Lines end in whitespace"
report "annotation properties are escaped for workflow commands"

new_case usage
rc=0
out=$("$CHECKER" 2>&1) || rc=$?
want_rc 2
want_out "Usage:"
rc=0
out=$("$CHECKER" "$ws/nope.json" 2>&1) || rc=$?
want_rc 2
want_out "manifest not found"
printf '{"other": 1}\n' >"$ws/bad.json"
rc=0
out=$("$CHECKER" "$ws/bad.json" 2>&1) || rc=$?
want_rc 2
want_out "has no readable .files object"
report "usage errors and unusable manifests exit 2"

echo ""
echo -e "Results: ${GREEN}$passed passed${NORMAL}, ${RED}$failed failed${NORMAL}"
[[ $failed -eq 0 ]]
