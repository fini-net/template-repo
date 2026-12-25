#!/usr/bin/env bash
# Test suite for the compliance_check OpenSSF heuristics (#373/#380)
# and the VEX document check (#499).
#
# The portable word-boundary regexes, the media/executable
# classification, and the VEX verdict are the things that can regress
# invisibly: someone "simplifies" a boundary back to GNU \b (silently
# literal under the BSD grep macOS ships), edits a classification
# pattern, or softens a verdict, and the only visible symptom is subtly
# wrong informational output. So this suite does not hardcode copies of
# the patterns - it extracts the live pattern strings from
# .just/compliance.just and exercises them, and drives the real recipe
# for the verdict:
#
#   - the CI-Tests test_cmds boundary: 'run: tox', 'jest', 'vitest',
#     'just pr_body_test' match; 'majestic' and 'adjust testing' do not
#   - the pull_request_target secrets boundary: '- ${{ secrets.A }}'
#     and 'secrets.BAR' match; 'mysecrets.foo' and 'FOOsecrets.BAR'
#     do not
#   - the sudo boundary: 'sudo', '- sudo', 'run: sudo make install'
#     match; 'sudoers' and 'pseudorandom' do not
#   - the classification pipeline (replicated here with the recipe's
#     extracted patterns) against a planted scratch git repo: a fake
#     ELF lands in executables, media files in the media count, a 1.7MB
#     blob in the large-blob count, and text files *named*
#     ELF-notes.md and PDF-spec.txt classify as neither, because
#     matching anchors to the `file` description after
#     the first ':' rather than the whole line, with a word boundary
#     required before each keyword
#   - the VEX tooling boundary: 'openvex' and 'vexctl' with portable
#     boundaries match (the vexctl install line, the generate script's
#     output path, an artifact named openvex-document); a bare 'vex'
#     does not, so neither 'pip install vex' nor an uppercase VEX step
#     name counts as tooling
#   - the VEX verdict, through the real compliance_check recipe in a
#     scratch workspace with an offline gh shim: no document and no
#     tooling is the yellow advisory, a vex/ directory or a
#     vexctl/openvex workflow without a document is red (the directory
#     verdict offering to remove an unrelated one), and an OpenVEX
#     document at either accepted path is green - the document wins over
#     the tooling.  A document that is empty, truncated, a lone {}, or has
#     no statements is red, and beats the tooling verdict too (#512)
#
# Needs bash, grep, file, git, plus just and jq for the VEX verdict
# section. Without `file` or `git` the classification section is
# skipped rather than failed, and without git, just, or jq so is the VEX
# verdict section (the boundary section always runs) - except in CI,
# where a missing tool fails the suite rather than letting it pass
# vacuously (mirrors repo_toml_stub_test.sh).
set -euo pipefail

# Color codes
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly NORMAL='\033[0m'

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
readonly REPO_ROOT
readonly COMPLIANCE_JUST="$REPO_ROOT/.just/compliance.just"

failures=0

pass() { printf '  %bPASS%b  %s\n' "$GREEN" "$NORMAL" "$1"; }
fail() { printf '  %bFAIL%b  %s\n' "$RED" "$NORMAL" "$1"; failures=$((failures + 1)); }

# Extract the single-quoted pattern that follows a marker on a recipe
# line: grep -oE finds "<marker>'<pattern>'", cut pulls the pattern from
# between the quotes, and an optional literal filter disambiguates
# repeated markers - or pins a nominally unique one, so a new grep
# added earlier in the recipe cannot silently re-target the
# first-match extraction. A missing line or empty pattern fails the
# suite - that is the drift tripwire: this suite cannot go green while
# the recipe quietly drifts away from it. An optional fourth argument
# pins the pattern's terminal token: the marker regex stops at the
# first quote, so a single quote inside a recipe pattern would
# truncate the extraction there and silently exercise a partial
# pattern - the suffix assertion makes that fail loudly instead. An
# optional fifth argument overrides the file to scan, used by the
# quote-injection self-test. Diagnostics go to stderr so they survive
# command substitution; extraction failures never touch the failures
# counter - every caller aborts the suite on rc 1.
extract_pattern() {
	local label=$1 marker=$2 filter=${3:-} terminal=${4:-} just_file=${5:-$COMPLIANCE_JUST}
	local match pattern
	match=$(grep -oE "${marker}[^']*'" "$just_file" | grep -F "$filter" | head -1 || true)
	if [[ -z "$match" ]]; then
		printf 'extract %s: pattern not found in %s\n' "$label" "$just_file" >&2
		return 1
	fi
	pattern=$(printf '%s' "$match" | cut -d"'" -f2)
	# Suffix match, not substring: a token appearing earlier in the
	# pattern satisfies a contains-check even after truncation past it,
	# while a suffix match pins the pattern's actual end.
	if [[ -n "$terminal" && "$pattern" != *"$terminal" ]]; then
		printf 'extract %s: pattern truncated - missing terminal token %s (single quote inside the pattern?)\n' "$label" "$terminal" >&2
		return 1
	fi
	printf '%s' "$pattern"
}

# assert_matches <label> <pattern> <input> <expected>
# expected = the matching lines joined with '|' and a trailing '|',
# mirroring the tr '\n' '|' pipeline output
assert_matches() {
	local label=$1 pattern=$2 input=$3 expected=$4
	local got
	got=$(printf '%s\n' "$input" | grep -E "$pattern" | tr '\n' '|' || true)
	if [[ "$got" == "$expected" ]]; then
		pass "$label ($got)"
	else
		fail "$label: expected [$expected] got [$got]"
	fi
}

echo -e "${BLUE}Testing compliance_check heuristics...${NORMAL}"

# ---- Boundary patterns, extracted live from the recipe ----
echo "Boundary patterns (extracted from compliance.just):"

test_cmds=$(extract_pattern 'test_cmds' "test_cmds='" 'vitest' 'just [a-z0-9_-]*test') ||
	{ printf '  suite aborted: cannot proceed without the test_cmds pattern\n' >&2; exit 1; }
assert_matches 'test_cmds word boundaries' "$test_cmds" \
	'run: tox
majestic
adjust testing
just pr_body_test
jest
vitest' \
	'run: tox|just pr_body_test|jest|vitest|'

secrets_pat=$(extract_pattern 'secrets boundary' "grep -lE '" 'secrets\.' 'secrets\.') ||
	{ printf '  suite aborted: cannot proceed without the secrets pattern\n' >&2; exit 1; }
# the '${{ secrets.* }}' fixtures are literal GitHub Actions expressions,
# deliberately single-quoted so nothing expands
# shellcheck disable=SC2016
assert_matches 'secrets left boundary' "$secrets_pat" \
	'- ${{ secrets.A }}
mysecrets.foo
secrets.BAR
FOOsecrets.BAR' \
	'- ${{ secrets.A }}|secrets.BAR|'

sudo_pat=$(extract_pattern 'sudo boundary' "grep -rlE '" 'sudo' 'sudo([^a-zA-Z0-9_]|$)') ||
	{ printf '  suite aborted: cannot proceed without the sudo pattern\n' >&2; exit 1; }
assert_matches 'sudo word boundaries' "$sudo_pat" \
	'run: sudo make install
sudoers
pseudorandom
sudo
- sudo' \
	'run: sudo make install|sudo|- sudo|'

# The VEX check counts openvex/vexctl as tooling, not the bare word: the
# Python virtualenv tool 'vex' and an uppercase VEX step name must stay
# out, or a workflow that merely uploads a document would read as red
vex_pat=$(extract_pattern 'vex boundary' "grep -rlE '" 'vexctl' 'vexctl)([^a-zA-Z0-9_]|$)') ||
	{ printf '  suite aborted: cannot proceed without the VEX tooling pattern\n' >&2; exit 1; }
assert_matches 'vex tooling boundaries' "$vex_pat" \
	'go install github.com/openvex/vexctl@latest
name: openvex-document
./vex/generate-vex.sh -o vex/openvex.json
pip install vex
- name: Upload VEX document
myopenvex.json
openvexample' \
	'go install github.com/openvex/vexctl@latest|name: openvex-document|./vex/generate-vex.sh -o vex/openvex.json|'

# Negative self-test for the terminal-token guard: a single quote
# inside a recipe pattern truncates the extraction at that point; the
# guard must turn that into a hard failure instead of silently
# exercising a partial pattern. Injected into a throwaway copy of
# compliance.just so the real recipe is never touched. The test
# asserts the specific truncation diagnostic rather than any failure -
# a missing marker must not masquerade as the guard firing - and fails
# loudly if the sed fixture no longer matches the recipe text. The trap
# covers the abort window between mktemp and the eager rm below.
neg_just=$(mktemp "${TMPDIR:-/tmp}/compliance-neg.XXXXXX")
trap 'rm -f "$neg_just"' EXIT
sed "s/PDF|icon resource)'/PDF|icon resource'x)/" "$COMPLIANCE_JUST" > "$neg_just"
if cmp -s "$neg_just" "$COMPLIANCE_JUST"; then
	fail "quote-injection: sed produced no change - update the injection fixture"
else
	neg_err=$(extract_pattern 'media_count' "grep -cE '" 'JPEG' 'icon resource)' "$neg_just" 2>&1 >/dev/null || true)
	if [[ "$neg_err" == *truncated* ]]; then
		pass "quote-injection: truncated media pattern fails the guard"
	else
		fail "quote-injection: expected a truncation diagnostic, got [$neg_err]"
	fi
fi
rm -f "$neg_just"

# ---- Classification pipeline vs a planted scratch repo ----
missing=""
command -v file >/dev/null 2>&1 || missing="${missing:+$missing }file"
command -v git >/dev/null 2>&1 || missing="${missing:+$missing }git"
if [[ -n "$missing" ]]; then
	if [[ -n "${CI:-}" ]]; then
		fail "classification section: missing tool(s): $missing (CI must not pass vacuously)"
	else
		echo -e "  ${YELLOW}SKIP${NORMAL}  classification section: missing tool(s): $missing, skipping (not CI)"
	fi
else
	echo "Classification pipeline (planted scratch repo):"

	exe_pat=$(extract_pattern 'executables' "grep -E '" 'Mach-O' 'MS Windows)') ||
		{ printf '  suite aborted: cannot proceed without the executables pattern\n' >&2; exit 1; }
	ico_pat=$(extract_pattern 'icon-resource exclusion' "grep -vE '" 'icon resource' 'icon resource') ||
		{ printf '  suite aborted: cannot proceed without the icon exclusion pattern\n' >&2; exit 1; }
	media_pat=$(extract_pattern 'media_count' "grep -cE '" 'JPEG' 'icon resource)') ||
		{ printf '  suite aborted: cannot proceed without the media pattern\n' >&2; exit 1; }

	scratch=$(mktemp -d "${TMPDIR:-/tmp}/compliance-test.XXXXXX")
	trap 'rm -rf "$scratch"' EXIT

	(
		cd "$scratch"
		git init -q .
		# 64-byte ELF header: enough for `file` on both BSD and GNU to
		# read e_ident/e_type/e_machine and report an ELF
		{ printf '\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x3e\x00'; head -c 46 /dev/zero; } > evil.elf
		printf '\xff\xd8\xff\xe0\x00\x10JFIF' > photo.jpg
		printf 'GIF89a' > anim.gif
		printf '\x00\x00\x01\x00\x01\x00\x10\x10\x00\x00\x01\x00\x20\x00\x68\x04\x00\x00\x16\x00\x00\x00(\x00\x00\x00\x10\x00\x00\x00\x20\x00\x00\x00\x01\x00\x20\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00' > favicon.ico
		# the PR #430 review regression files: `file` describes them by
		# content ("ASCII text"), the patterns must not read the path
		printf 'text about ELF binaries, named to tempt the whole-line match\n' > ELF-notes.md
		printf 'text about PDFs, named to tempt the whole-line match\n' > PDF-spec.txt
		# >1MB of zeros: `file` reports "data" on both BSD and GNU, so the
		# large-blob count gets exercised without touching media
		head -c 1765185 /dev/zero > big.bin
		git add -A
	)

	file_types=$(cd "$scratch" && git ls-files -z | xargs -0 file -- 2>/dev/null || true)
	executables=$(printf '%s\n' "$file_types" | grep -E "$exe_pat" | grep -vE "$ico_pat" | cut -d: -f1 || true)
	media_count=$(printf '%s\n' "$file_types" | grep -cE "$media_pat" || true)
	large_blobs=$(cd "$scratch" && git ls-files -z | xargs -0 wc -c 2>/dev/null | awk '$1 > 1000000 && $2 != "total" {found++} END {print found+0}')

	printf '  scratch file(1) output:\n'
	while IFS= read -r line; do
		printf '    %s\n' "$line"
	done <<<"$file_types"

	if [[ "$executables" == "evil.elf" ]]; then
		pass "executables exactly [evil.elf]; favicon.ico and ELF-notes.md stay out"
	else
		fail "executables expected exactly [evil.elf], got [$executables]"
	fi
	if [[ "$media_count" == 3 ]]; then
		pass "jpg/gif/ico -> media_count 3 (PDF-spec.txt stays out)"
	else
		fail "media_count expected 3, got [$media_count]"
	fi
	if [[ "$large_blobs" == 1 ]]; then
		pass "1.7MB blob -> large_blobs 1"
	else
		fail "large_blobs expected 1, got [$large_blobs]"
	fi
fi

# ---- VEX verdict: the real compliance_check recipe in a scratch workspace ----
# The VEX check has three verdicts - document, tooling with no document,
# neither - and this repo only ever exercises the last one, so the green
# and red branches would never run in CI without these fixtures.  The
# real recipe runs from a copy of compliance.just in a scratch workspace
# with an offline gh shim first on PATH (every gh call fails, which the
# recipe tolerates by design), so nothing depends on network or auth.
# A git repo is initialized because the recipe's git ls-files pipelines
# abort it under set -euo pipefail outside one.  Like the classification
# section, a missing tool skips this section outside CI and fails the
# suite in CI.
missing=""
command -v git >/dev/null 2>&1 || missing="${missing:+$missing }git"
command -v just >/dev/null 2>&1 || missing="${missing:+$missing }just"
command -v jq >/dev/null 2>&1 || missing="${missing:+$missing }jq"
if [[ -n "$missing" ]]; then
	if [[ -n "${CI:-}" ]]; then
		fail "VEX verdict section: missing tool(s): $missing (CI must not pass vacuously)"
	else
		echo -e "  ${YELLOW}SKIP${NORMAL}  VEX verdict section: missing tool(s): $missing, skipping (not CI)"
	fi
else
	echo "VEX verdict (real compliance_check recipe, scratch workspace):"

	# The classification scratch repo is finished; its EXIT trap slot now
	# guards this section's workspace (one trap, one live temp dir)
	if [[ -d "${scratch:-}" ]]; then
		rm -rf "$scratch"
	fi
	vex_ws=$(mktemp -d "${TMPDIR:-/tmp}/compliance-vex-test.XXXXXX")
	trap 'rm -rf "$vex_ws"' EXIT
	mkdir -p "$vex_ws/.just" "$vex_ws/shims"
	cp "$COMPLIANCE_JUST" "$vex_ws/.just/compliance.just"
	printf '%s\n' "import '.just/compliance.just'" >"$vex_ws/justfile"
	printf '%s\n' '#!/usr/bin/env bash' 'echo "compliance_test gh shim: offline" >&2' 'exit 1' >"$vex_ws/shims/gh"
	chmod +x "$vex_ws/shims/gh"
	(
		cd "$vex_ws" || exit 1
		GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null \
			git -c init.defaultBranch=main init -q .
		# not a leftover: the Binary-Artifacts check reads git ls-files,
		# so the index gets the workspace files to list
		GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null \
			git add -A
	)

	# vex_reset: back to a workspace with neither a document nor tooling
	vex_reset() {
		rm -rf "$vex_ws/vex" "$vex_ws/openvex.json" "$vex_ws/.github"
	}

	# vex_minimal <path>: the smallest document the minimal shape check
	# accepts, with the fields the OpenVEX spec requires
	vex_minimal() {
		printf '%s\n' '{' \
			'  "@context": "https://openvex.dev/ns/v0.2.0",' \
			'  "@id": "https://example.invalid/vex/compliance-test",' \
			'  "author": "compliance_test",' \
			'  "timestamp": "2026-12-25T00:00:00Z",' \
			'  "version": 1,' \
			'  "statements": [' \
			'    {' \
			'      "vulnerability": {"name": "CVE-2026-0001"},' \
			'      "products": [{"@id": "pkg:github/example/example"}],' \
			'      "status": "not_affected",' \
			'      "justification": "vulnerable_code_not_present"' \
			'    }' \
			'  ]' \
			'}' >"$1"
	}

	# vex_verdict <label> <wanted color code: 32 green, 31 red, 33 yellow>
	# <wanted text glob, matched after the [vex] tag>
	# Runs the real recipe in the workspace and checks its one [vex] line.
	# The leading SGR sequence is reduced to its color code and the escapes
	# are stripped from the text, so a verdict that changes color or loses
	# a fact (the path found, which tooling) fails while the wording stays
	# free to change.  A non-zero recipe exit, more or fewer than one [vex]
	# line, or a color or text mismatch all fail.
	vex_verdict() {
		local label=$1 want_color=$2 want_text=$3
		local out line color text count rc=0
		out=$(cd "$vex_ws" && PATH="$vex_ws/shims:$PATH" \
			GIT_CEILING_DIRECTORIES="$vex_ws" \
			GIT_CONFIG_GLOBAL=/dev/null \
			GIT_CONFIG_SYSTEM=/dev/null \
			just compliance_check 2>/dev/null) || rc=$?
		count=$(printf '%s\n' "$out" | grep -cF '[vex] ' || true)
		line=$(printf '%s\n' "$out" | grep -F '[vex] ' | head -1 || true)
		color=${line#*$'\033['}
		color=${color%%m*}
		color=${color##*;}
		text=$(printf '%s' "$line" | sed $'s/\033\\[[0-9;]*m//g')
		if [[ "$rc" -ne 0 ]]; then
			fail "$label: compliance_check exited $rc; it is report-only and should exit 0"
		elif [[ "$count" -ne 1 ]]; then
			fail "$label: expected exactly one [vex] line, got $count"
		elif [[ "$color" != "$want_color" ]]; then
			fail "$label: expected color $want_color, got [$color] for [$text]"
		elif [[ "$text" != "[vex] "$want_text ]]; then
			fail "$label: expected text matching [$want_text], got [$text]"
		else
			pass "$label"
		fi
	}

	vex_verdict 'no document and no tooling -> yellow advisory' 33 'No VEX document*'

	mkdir -p "$vex_ws/vex"
	printf '%s\n' '#!/bin/sh' >"$vex_ws/vex/generate-vex.sh"
	vex_verdict 'vex/ script without a document -> red, names the directory, offers removal' 31 'VEX tooling present (the vex/ directory)*remove the directory if it is unrelated*'

	vex_reset
	mkdir -p "$vex_ws/.github/workflows"
	printf '%s\n' 'name: VEX Generation' 'jobs:' '  scan:' '    runs-on: ubuntu-latest' \
		'    steps:' '      - run: go install github.com/openvex/vexctl@latest' >"$vex_ws/.github/workflows/vex.yml"
	vex_verdict 'workflow with vexctl but no document -> red, names the workflow' 31 'VEX tooling present (a workflow)*result.'

	# the bare word is not tooling: a workflow that only handles a document
	# (generated elsewhere), with nothing in the tree, stays an advisory
	printf '%s\n' 'name: VEX Generation' 'jobs:' '  publish:' '    runs-on: ubuntu-latest' \
		'    steps:' '      - name: Upload VEX document' '        run: ./publish.sh' >"$vex_ws/.github/workflows/vex.yml"
	vex_verdict 'workflow naming only VEX -> yellow advisory, not red' 33 'No VEX document*'

	vex_reset
	mkdir -p "$vex_ws/vex"
	printf '%s\n' '#!/bin/sh' >"$vex_ws/vex/generate-vex.sh"
	vex_minimal "$vex_ws/vex/openvex.json"
	vex_verdict 'vex/openvex.json beside the script -> green, document wins' 32 'VEX document found (vex/openvex.json)*'

	# a document that cannot be used beats the tooling verdict (#512)
	printf '%s\n' '{"@context": "https://openvex.dev/ns/v0.2.0",' >"$vex_ws/vex/openvex.json"
	vex_verdict 'truncated vex/openvex.json beside the script -> red, document verdict' 31 'VEX document vex/openvex.json is not a single valid JSON document*'

	vex_reset
	vex_minimal "$vex_ws/openvex.json"
	vex_verdict 'root openvex.json -> green' 32 'VEX document found (openvex.json)*'

	: >"$vex_ws/openvex.json"
	vex_verdict 'empty openvex.json -> red, not JSON' 31 'VEX document openvex.json is not a single valid JSON document*'

	printf '%s\n' '{}' '{}' >"$vex_ws/openvex.json"
	vex_verdict 'two concatenated values -> red, not one document' 31 'VEX document openvex.json is not a single valid JSON document*'

	printf '%s\n' '{}' >"$vex_ws/openvex.json"
	vex_verdict 'lone {} -> red, not OpenVEX' 31 'VEX document openvex.json does not look like OpenVEX*'

	printf '%s\n' '{"@context": "https://openvex.dev/ns/v0.2.0", "statements": []}' >"$vex_ws/openvex.json"
	vex_verdict 'empty statements array -> red, not OpenVEX' 31 'VEX document openvex.json does not look like OpenVEX*'

	printf '%s\n' '{"@context": "https://example.invalid/ns", "statements": [{}]}' >"$vex_ws/openvex.json"
	vex_verdict 'foreign @context -> red, not OpenVEX' 31 'VEX document openvex.json does not look like OpenVEX*'

	rm -rf "$vex_ws"
fi

echo ""
if [[ "$failures" -eq 0 ]]; then
	printf '%bAll compliance heuristic tests passed!%b\n' "$GREEN" "$NORMAL"
	exit 0
fi
printf '%bSome compliance heuristic tests failed%b\n' "$RED" "$NORMAL"
exit 1
