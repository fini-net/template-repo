#!/usr/bin/env bash
# Test suite for the reclean audit recipe (.just/template-sync.just)
# and the validate_cleaned_path guard (.just/lib/common.sh).
#
# The audit is driven through the real reclean recipe in temp
# workspaces that mirror a derived repo: a justfile importing the real
# template-sync.just, a stub .repo.toml pointing at other-org/
# derived-repo, a local CHECKSUMS.json fixture passed as the optional
# manifest argument (so no network is needed), and a real git remote
# for the org/repo extraction the SUPPORT.md fix uses.
#
# Cases: a clean fork reports no debris; debris from every audit
# (leftover cleaned files, stale justfile imports, missing vendored
# attribute, stale SUPPORT.md links) is found, fixed on y and left
# alone on n; a single-star .just/* vendored line is flagged as
# insufficient and upgraded; negated vendored lines
# (-linguist-vendored, linguist-vendored=false) do not read as
# vendored; a leading-slash /.just/** vendored line reads as vendored
# (#492) and a y-fix appends no duplicate; a /.just/* line lands in
# the single-star insufficiency branch and is upgraded to the
# canonical ** form; the `each` token prompts
# per finding (all-yes fixes everything, a selective n keeps just
# that finding, all-no leaves everything as-is, EOF after some
# answers skips the rest); an unknown second
# argument errors instead of being silently ignored; identical
# duplicate import lines are one finding whose strip removes every
# copy; a dangling
# symlink at a cleaned path is reported and
# removed without following the link; an entry resolving through a
# symlinked parent directory is declined; manifest entries outside
# the clean_template removal charter and directories outside the
# rm -rf allowlist are reported but never touched; a .repo.toml
# comment merely mentioning the template does not trigger the
# refusal; a template-shaped .repo.toml gets the informational
# refusal; a missing manifest path errors; a missing SUPPORT.md is
# skipped without failing the audit.
#
# This mirrors the recipe-mode coverage template_sync_test.sh added
# for the checksums gates (#354) and repo_urls_test.sh's recipe mode
# (#420). The recipe modes need just, jq, and git on PATH; without
# them that section is skipped rather than failed (unit tests still
# run).
set -euo pipefail

# Color codes
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly NORMAL='\033[0m'

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
readonly REPO_ROOT
readonly COMMON_FILE="$REPO_ROOT/.just/lib/common.sh"

passed=0
failed=0
skipped=0

# shellcheck source=.just/lib/common.sh
source "$COMMON_FILE"
# shellcheck source=.just/lib/repo_urls.sh
source "$REPO_ROOT/.just/lib/repo_urls.sh"

pass() {
	echo -e "${GREEN}✓${NORMAL} $1"
	((passed += 1))
}

fail() {
	echo -e "${RED}✗${NORMAL} $1"
	((failed += 1))
}

# Assert validate_cleaned_path's verdict for a path - or acceptance,
# when expected is the literal ACCEPT.
expect_charter() {
	local label="$1" path="$2" expected="$3"
	local rc=0

	validate_cleaned_path "$path" || rc=$?

	if [[ "$expected" == "ACCEPT" ]]; then
		if [[ $rc -eq 0 ]]; then
			pass "$label"
		else
			fail "$label - expected acceptance, got rejection"
		fi
	elif [[ $rc -ne 0 ]]; then
		pass "$label"
	else
		fail "$label - expected rejection, got acceptance"
	fi
}

# The validate_cleaned_path worked examples from common.sh, plus the
# charter edges: entries the clean_template removal set legitimately
# contains must be accepted, and anything rm-able outside the
# charter (README.md, .git, absolute paths, traversal) must be
# rejected so a drifted or hostile manifest cannot turn reclean into
# a file-shredder for arbitrary repo paths.
test_validate_cleaned_path() {
	local f=validate_cleaned_path

	expect_charter "$f: .just module" ".just/CHECKSUMS.json" ACCEPT
	expect_charter "$f: .just lib script" ".just/lib/generate_checksums.sh" ACCEPT
	expect_charter "$f: cleaned directory" ".just/test" ACCEPT
	expect_charter "$f: workflow" ".github/workflows/template-sync.yml" ACCEPT
	expect_charter "$f: root codecov.yml" "codecov.yml" ACCEPT
	expect_charter "$f: docs file" "docs/template-repo-banner.png" ACCEPT
	expect_charter "$f: root file outside the charter" "README.md" REJECT
	expect_charter "$f: bare .git directory" ".git" REJECT
	expect_charter "$f: parent traversal" "../evil.sh" REJECT
	expect_charter "$f: embedded traversal" ".just/../evil.sh" REJECT
	expect_charter "$f: absolute path" "/etc/hosts" REJECT
	expect_charter "$f: trailing slash names a subtree" ".github/" REJECT
	expect_charter "$f: trailing slash on a file path" ".just/test/" REJECT
	expect_charter "$f: empty path segment" ".just//x.sh" REJECT
	expect_charter "$f: backslash" 'src/a\b.sh' REJECT
	expect_charter "$f: empty string" "" REJECT
	expect_charter "$f: control char" $'.just/a\nb.sh' REJECT
}

recipe_tools_available() {
	local tool
	for tool in just jq git; do
		command -v "$tool" >/dev/null 2>&1 || return 1
	done
	return 0
}

# Write the local manifest fixture reclean audits against. Argument 1
# names the cleaned_files array to embed - "standard" for the plain
# removal set, "hostile" for the charter-refusal case.
write_manifest() {
	local manifest="$1" kind="$2"

	if [[ "$kind" == "hostile" ]]; then
		cat >"$manifest" <<'EOF'
{
	"schema_version": "1.0",
	"generated_at": "2026-12-07T00:00:00Z",
	"template_repo": "https://github.com/fini-net/template-repo",
	"files": {},
	"cleaned_files": [
		".just/CHECKSUMS.json",
		"README.md",
		"../outside-repo.sh",
		"/etc/hosts"
	]
}
EOF
	elif [[ "$kind" == "hostile_dirs" ]]; then
		cat >"$manifest" <<'EOF'
{
	"schema_version": "1.0",
	"generated_at": "2026-12-07T00:00:00Z",
	"template_repo": "https://github.com/fini-net/template-repo",
	"files": {},
	"cleaned_files": [
		".just/CHECKSUMS.json",
		".just/lib",
		".github/"
	]
}
EOF
	else
		cat >"$manifest" <<'EOF'
{
	"schema_version": "1.0",
	"generated_at": "2026-12-07T00:00:00Z",
	"template_repo": "https://github.com/fini-net/template-repo",
	"files": {},
	"cleaned_files": [
		".just/CHECKSUMS.json",
		".just/testing.just",
		".just/test",
		".just/lib/generate_checksums.sh",
		".github/workflows/template-sync.yml",
		"codecov.yml"
	]
}
EOF
	fi
}

# Build a derived-repo workspace: real modules, stub .repo.toml
# (must NOT name fini-net/template-repo, or the audit refuses), a
# real git remote for origin_org_repo, and a .gitattributes plus
# SUPPORT.md shaped per arguments:
#   $4 attr: "plain" (no vendored line), "double-star" (** present),
#            "single-star" (* present), "leading-slash" (/.just/**),
#            "leading-slash-single-star" (/.just/*),
#            "negated" (lines that un-vendor the tree)
#   $5 support: "stale" (template URLs) or "repointed"
#   $6 imports: "stale" (leftover import? lines) or "clean"
# The manifest is written to $ws/manifest.json ("standard" unless $7).
build_workspace() {
	local ws="$1" origin_url="$2" attr="$3" support="$4" imports="$5"
	local kind="${6:-standard}"

	mkdir -p "$ws/.just/lib" "$ws/.github"
	cp "$REPO_ROOT/.just/template-sync.just" "$ws/.just/"
	cp "$REPO_ROOT/.just/lib/common.sh" "$REPO_ROOT/.just/lib/repo_urls.sh" "$ws/.just/lib/"

	# A bare derived-repo justfile with no `set positional-arguments`
	# (the recipe's [positional-arguments] attribute keeps it
	# self-contained, #367). Leftover import? lines survive a real
	# fork that was cleaned by an older template version - just
	# tolerates optional imports of missing files.
	{
		if [[ "$imports" == "stale" ]]; then
			echo "import? '.just/testing.just'"
			echo "import? '.just/clean-template.just'"
		fi
		echo "import '.just/template-sync.just'"
	} >"$ws/justfile"

	cat >"$ws/.repo.toml" <<'EOF'
# stub .repo.toml for reclean_test - shape only, values arbitrary
[about]
description = "derived repo"
topics = ["testing"]

[urls]
git_ssh = "git@github.com:other-org/derived-repo.git"
web_url = "https://github.com/other-org/derived-repo"
EOF

	git -C "$ws" init -q
	git -C "$ws" remote add origin "$origin_url"

	case "$attr" in
	plain)
		printf '* text=auto\n*.md text\n' >"$ws/.gitattributes"
		;;
	double-star)
		printf '* text=auto\n.just/** linguist-vendored\n' >"$ws/.gitattributes"
		;;
	single-star)
		printf '* text=auto\n.just/* linguist-vendored\n' >"$ws/.gitattributes"
		;;
	leading-slash)
		# A leading / is semantically a no-op for a pattern that
		# already contains a slash, and is a common spelling in the
		# wild (#492)
		printf '* text=auto\n/.just/** linguist-vendored\n' >"$ws/.gitattributes"
		;;
	leading-slash-single-star)
		# The same fnmatch insufficiency as single-star, spelled
		# with a leading slash (#492)
		printf '* text=auto\n/.just/* linguist-vendored\n' >"$ws/.gitattributes"
		;;
	negated)
		# Lines that un-set or refuse the attribute must not read as
		# vendored
		printf '* text=auto\n.just/** -linguist-vendored\n.just/** linguist-vendored=false\n' >"$ws/.gitattributes"
		;;
	esac

	if [[ "$support" == "stale" ]]; then
		cp "$REPO_ROOT/.github/SUPPORT.md" "$ws/.github/SUPPORT.md"
	else
		# Fixture prep via the real transform keeps the "repointed"
		# fixture from drifting from repoint_support_md's behavior
		repoint_support_md "$REPO_ROOT/.github/SUPPORT.md" \
			other-org derived-repo >"$ws/.github/SUPPORT.md"
	fi

	write_manifest "$ws/manifest.json" "$kind"
}

# Seed the full debris set: one file per manifest entry, a directory
# with content, plus files that must NOT be touched (README.md).
seed_debris() {
	local ws="$1"

	touch "$ws/.just/CHECKSUMS.json" "$ws/.just/testing.just"
	mkdir -p "$ws/.just/test/fixtures"
	touch "$ws/.just/test/fixtures/sample"
	touch "$ws/.just/lib/generate_checksums.sh"
	mkdir -p "$ws/.github/workflows"
	touch "$ws/.github/workflows/template-sync.yml"
	touch "$ws/codecov.yml"
	printf '# README of the derived repo\n' >"$ws/README.md"
}

# Run the real reclean recipe in the workspace with the given recipe
# arguments ($3, default the local manifest; append the `each` token
# for per-finding mode) and the given stdin (prompt answers, one per
# line for each-mode).
run_reclean() {
	local ws="$1" answer="$2" args="${3:-manifest.json}"
	(
		cd "$ws" || exit 1
		# shellcheck disable=SC2086  # $args is a deliberate word list
		just reclean $args <<<"$answer" 2>&1
	)
}

# Report a recipe-mode case: $1 label, $2 accumulated problem string,
# $3 captured recipe output (printed on failure for debugging).
report_case() {
	local label="$1" problems="$2" out="$3"

	if [[ -z "$problems" ]]; then
		pass "$label"
	else
		fail "$label - $problems"
		echo "    --- recipe output ---"
		echo "    ${out//$'\n'/$'\n'    }"
		echo "    --- end output ---"
	fi
}

# A fully-cleaned fork: every manifest entry absent, imports stripped,
# vendored attribute present, SUPPORT.md repointed - reclean must
# report zero debris and exit 0 without prompting.
test_clean_fork() {
	local ws out rc=0 problems=""
	local label="clean fork: no debris found"

	ws=$(mktemp -d -t reclean_clean.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		double-star repointed clean

	out=$(run_reclean "$ws" "") || rc=$?

	[[ $rc -eq 0 ]] || problems+="exit code $rc (want 0); "
	grep -q "Clean - no template debris found" <<<"$out" \
		|| problems+="clean message missing; "
	grep -q "Auditing for template debris" <<<"$out" \
		|| problems+="audit header missing; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# The full debris set: files from every audit are reported, and y
# removes the charter-legal entries, strips the stale imports, adds
# the vendored attribute, and repoints SUPPORT.md.
test_fix_on_yes() {
	local ws out rc=0 problems=""
	local label="debris found: y fixes files, imports, attribute, SUPPORT.md"

	ws=$(mktemp -d -t reclean_fix.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		plain stale stale
	seed_debris "$ws"

	out=$(run_reclean "$ws" "y") || rc=$?

	[[ $rc -eq 0 ]] || problems+="exit code $rc (want 0); "
	grep -q "Found 10 issue(s)" <<<"$out" \
		|| problems+="finding count missing; "
	grep -q "indistinguishable from debris" <<<"$out" \
		|| problems+="re-added-file caution missing from the prompt; "
	[[ ! -e "$ws/.just/CHECKSUMS.json" ]] || problems+=".just/CHECKSUMS.json left behind; "
	[[ ! -e "$ws/.just/testing.just" ]] || problems+=".just/testing.just left behind; "
	[[ ! -d "$ws/.just/test" ]] || problems+=".just/test directory left behind; "
	[[ ! -e "$ws/.just/lib/generate_checksums.sh" ]] \
		|| problems+=".just/lib/generate_checksums.sh left behind; "
	[[ ! -e "$ws/.github/workflows/template-sync.yml" ]] \
		|| problems+=".github/workflows/template-sync.yml left behind; "
	[[ ! -e "$ws/codecov.yml" ]] || problems+="codecov.yml left behind; "
	if grep -q "import.*testing\.just" "$ws/justfile"; then
		problems+="testing import line left behind; "
	fi
	if grep -q "import.*clean-template\.just" "$ws/justfile"; then
		problems+="clean-template import line left behind; "
	fi
	[[ ! -e "$ws/justfile.tmp" ]] || problems+="justfile.tmp left behind; "
	grep -qE '^[[:space:]]*\.just/\*\*[[:space:]]+linguist-vendored' "$ws/.gitattributes" \
		|| problems+=".just/** linguist-vendored not added; "
	if grep -qF "fini-net/template-repo/issues" "$ws/.github/SUPPORT.md"; then
		problems+="SUPPORT.md still links to the template tracker; "
	fi
	grep -qF "https://github.com/other-org/derived-repo/issues" "$ws/.github/SUPPORT.md" \
		|| problems+="SUPPORT.md not repointed at this repo; "
	[[ -e "$ws/README.md" ]] || problems+="README.md collateral damage; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# The refusal path: n (or EOF) leaves every finding exactly as it was
# and exits 1 so CI can detect the uncleanness.
test_refusal_on_no() {
	local ws out rc=0 problems=""
	local label="debris found: n leaves everything as-is, exits 1"

	ws=$(mktemp -d -t reclean_refuse.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		plain stale stale
	seed_debris "$ws"

	out=$(run_reclean "$ws" "n") || rc=$?

	[[ $rc -eq 1 ]] || problems+="exit code $rc (want 1); "
	grep -q "Leaving everything as-is" <<<"$out" \
		|| problems+="refusal message missing; "
	[[ -e "$ws/.just/CHECKSUMS.json" ]] || problems+=".just/CHECKSUMS.json was removed anyway; "
	[[ -e "$ws/.just/testing.just" ]] || problems+=".just/testing.just was removed anyway; "
	[[ -d "$ws/.just/test" ]] || problems+=".just/test was removed anyway; "
	if ! grep -q "import.*testing\.just" "$ws/justfile"; then
		problems+="import line stripped anyway; "
	fi
	if grep -qE '^[[:space:]]*\.just/\*\*[[:space:]]+linguist-vendored' "$ws/.gitattributes"; then
		problems+="vendored attribute added anyway; "
	fi
	if ! grep -qF "fini-net/template-repo/issues" "$ws/.github/SUPPORT.md"; then
		problems+="SUPPORT.md repointed anyway; "
	fi

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# each-mode: the `each` token replaces the all-or-nothing prompt
# with one y/N per finding - files in manifest order, then the import
# lines, the vendored attribute, SUPPORT.md. All yes reaches the same
# end state as the all-or-nothing y.
test_each_mode_all_yes() {
	local ws out rc=0 problems=""
	local label="each-mode: y to every prompt fixes everything, exit 0"

	ws=$(mktemp -d -t reclean_eachyes.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		plain stale stale
	seed_debris "$ws"

	# 10 findings: 6 manifest entries, 2 import lines, the vendored
	# attribute, SUPPORT.md - one y each
	out=$(run_reclean "$ws" "$(printf 'y\n%.0s' {1..10})" "manifest.json each") || rc=$?

	[[ $rc -eq 0 ]] || problems+="exit code $rc (want 0); "
	grep -q "Per-finding mode" <<<"$out" \
		|| problems+="per-finding mode banner missing; "
	grep -q "Remove .just/CHECKSUMS.json? (y/N)" <<<"$out" \
		|| problems+="per-file prompt missing; "
	grep -q "Repoint .github/SUPPORT.md at this repo (y/N)" <<<"$out" \
		|| problems+="SUPPORT.md prompt missing; "
	if grep -q "Fix all of the above" <<<"$out"; then
		problems+="all-or-nothing prompt shown in each-mode; "
	fi
	[[ ! -e "$ws/.just/CHECKSUMS.json" ]] || problems+=".just/CHECKSUMS.json left behind; "
	[[ ! -d "$ws/.just/test" ]] || problems+=".just/test directory left behind; "
	[[ ! -e "$ws/codecov.yml" ]] || problems+="codecov.yml left behind; "
	if grep -q "import.*testing\.just" "$ws/justfile"; then
		problems+="testing import line left behind; "
	fi
	grep -qE '^[[:space:]]*\.just/\*\*[[:space:]]+linguist-vendored' "$ws/.gitattributes" \
		|| problems+=".just/** linguist-vendored not added; "
	grep -qF "https://github.com/other-org/derived-repo/issues" "$ws/.github/SUPPORT.md" \
		|| problems+="SUPPORT.md not repointed; "
	[[ -e "$ws/README.md" ]] || problems+="README.md collateral damage; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# each-mode, selective: an n answers only its own finding - here the
# first manifest entry and the testing.just import line are kept while
# everything else is fixed, and the run exits 1 because the skipped
# findings are still debris.
test_each_mode_selective() {
	local ws out rc=0 problems=""
	local label="each-mode: selective n keeps just that finding, exit 1"

	ws=$(mktemp -d -t reclean_eachsel.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		plain stale stale
	seed_debris "$ws"

	# Manifest order (.just/CHECKSUMS.json first), then the
	# testing.just import line: n for those two, y for the rest
	out=$(run_reclean "$ws" $'n\ny\ny\ny\ny\ny\nn\ny\ny\ny' "manifest.json each") || rc=$?

	[[ $rc -eq 1 ]] || problems+="exit code $rc (want 1); "
	[[ -e "$ws/.just/CHECKSUMS.json" ]] \
		|| problems+=".just/CHECKSUMS.json removed despite the n; "
	[[ ! -e "$ws/.just/testing.just" ]] \
		|| problems+=".just/testing.just left behind; "
	[[ ! -d "$ws/.just/test" ]] || problems+=".just/test left behind; "
	[[ ! -e "$ws/codecov.yml" ]] || problems+="codecov.yml left behind; "
	grep -q "import.*testing\.just" "$ws/justfile" \
		|| problems+="declined import line was stripped anyway; "
	if grep -q "import.*clean-template\.just" "$ws/justfile"; then
		problems+="approved import line left behind; "
	fi
	grep -qE '^[[:space:]]*\.just/\*\*[[:space:]]+linguist-vendored' "$ws/.gitattributes" \
		|| problems+=".just/** linguist-vendored not added; "
	grep -qF "https://github.com/other-org/derived-repo/issues" "$ws/.github/SUPPORT.md" \
		|| problems+="SUPPORT.md not repointed; "
	grep -q "finding(s) left as-is" <<<"$out" \
		|| problems+="skipped summary missing; "
	[[ -e "$ws/README.md" ]] || problems+="README.md collateral damage; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# each-mode, all-no: every finding is left exactly as it was - the
# per-finding twin of the all-or-nothing n.
test_each_mode_all_no() {
	local ws out rc=0 problems=""
	local label="each-mode: n to every prompt leaves everything as-is, exit 1"

	ws=$(mktemp -d -t reclean_eachno.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		plain stale stale
	seed_debris "$ws"

	out=$(run_reclean "$ws" "$(printf 'n\n%.0s' {1..10})" "manifest.json each") || rc=$?

	[[ $rc -eq 1 ]] || problems+="exit code $rc (want 1); "
	[[ -e "$ws/.just/CHECKSUMS.json" ]] \
		|| problems+=".just/CHECKSUMS.json was removed anyway; "
	[[ -e "$ws/.just/testing.just" ]] \
		|| problems+=".just/testing.just was removed anyway; "
	if ! grep -q "import.*testing\.just" "$ws/justfile"; then
		problems+="import line stripped anyway; "
	fi
	if grep -qE '^[[:space:]]*\.just/\*\*[[:space:]]+linguist-vendored' "$ws/.gitattributes"; then
		problems+="vendored attribute added anyway; "
	fi
	if ! grep -qF "fini-net/template-repo/issues" "$ws/.github/SUPPORT.md"; then
		problems+="SUPPORT.md repointed anyway; "
	fi

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# Identical duplicate import lines are one finding, because the strip
# removes every copy of a line: collecting per copy would let an
# approved first copy silently remove a declined second copy while
# crediting it as skipped. Declining keeps every copy; approving
# removes every copy.
test_duplicate_import_deduped() {
	local ws out rc=0 problems=""
	local label="duplicate import lines: one finding, one prompt, all copies together"

	ws=$(mktemp -d -t reclean_dupimport.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		double-star repointed clean
	cat >"$ws/justfile" <<'EOF'
import '.just/template-sync.just'
import? '.just/testing.just'
import? '.just/testing.just'
EOF

	out=$(run_reclean "$ws" "n" "manifest.json each") || rc=$?

	[[ $rc -eq 1 ]] || problems+="decline exit code $rc (want 1); "
	grep -q "Found 1 issue(s)" <<<"$out" \
		|| problems+="duplicate lines counted as separate findings; "
	[[ $(grep -c "import.*testing\.just" "$ws/justfile") -eq 2 ]] \
		|| problems+="declined copies did not all survive; "
	grep -q "1 finding(s) left as-is" <<<"$out" \
		|| problems+="skipped summary missing or double-counted; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"

	ws=$(mktemp -d -t reclean_dupimport2.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		double-star repointed clean
	cat >"$ws/justfile" <<'EOF'
import '.just/template-sync.just'
import? '.just/testing.just'
import? '.just/testing.just'
EOF
	problems=""
	rc=0
	out=$(run_reclean "$ws" "y" "manifest.json each") || rc=$?

	[[ $rc -eq 0 ]] || problems+="approve exit code $rc (want 0); "
	if grep -q "import.*testing\.just" "$ws/justfile"; then
		problems+="a copy survived the approved strip; "
	fi
	grep -q "import '.just/template-sync.just'" "$ws/justfile" \
		|| problems+="the user's own import was stripped; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A CRLF justfile (#516): the stale import line carries a trailing \r,
# and the whole-line strip has to match it as written. y strips both
# CRLF stale imports, and the user's own CRLF line survives byte for byte.
test_crlf_import_stripped() {
	local ws out rc=0 problems=""
	local label="CRLF justfile: stale imports stripped, user import kept"

	ws=$(mktemp -d -t reclean_crlf.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		double-star repointed clean
	printf "import? '.just/testing.just'\r\nimport '.just/template-sync.just'\r\nimport? '.just/clean-template.just'\r\n" >"$ws/justfile"

	out=$(run_reclean "$ws" "y") || rc=$?

	[[ $rc -eq 0 ]] || problems+="exit code $rc (want 0); "
	if grep -q "testing\.just\|clean-template\.just" "$ws/justfile"; then
		problems+="a CRLF stale import survived the strip; "
	fi
	[[ "$(cat "$ws/justfile")" == "import '.just/template-sync.just'"$'\r' ]] \
		|| problems+="the user's CRLF import line did not survive as written; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# An exhausted stdin mid-prompts counts as n for the remaining
# findings: the answered ones are fixed, the rest are left as-is and
# reported.
test_each_mode_eof_is_no() {
	local ws out rc=0 problems=""
	local label="each-mode: EOF after the first answers skips the remaining findings"

	ws=$(mktemp -d -t reclean_eacheof.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		plain stale stale
	seed_debris "$ws"

	# Answers for the first two findings only; the other eight reads
	# hit EOF and count as n
	out=$(run_reclean "$ws" $'y\ny' "manifest.json each") || rc=$?

	[[ $rc -eq 1 ]] || problems+="exit code $rc (want 1); "
	[[ ! -e "$ws/.just/CHECKSUMS.json" ]] \
		|| problems+=".just/CHECKSUMS.json left behind; "
	[[ ! -e "$ws/.just/testing.just" ]] \
		|| problems+=".just/testing.just left behind; "
	[[ -d "$ws/.just/test" ]] \
		|| problems+=".just/test was removed despite EOF; "
	[[ -e "$ws/codecov.yml" ]] \
		|| problems+="codecov.yml was removed despite EOF; "
	grep -q "8 finding(s) left as-is" <<<"$out" \
		|| problems+="skipped summary missing; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A single-star .just/* vendored line is insufficient (fnmatch does
# not cross into .just/lib/), so reclean flags it and the fix appends
# the ** form alongside.
test_single_star_upgraded() {
	local ws out rc=0 problems=""
	local label="single-star vendored line flagged and upgraded to **"

	ws=$(mktemp -d -t reclean_star.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		single-star repointed clean

	out=$(run_reclean "$ws" "y") || rc=$?

	[[ $rc -eq 0 ]] || problems+="exit code $rc (want 0); "
	grep -q "misses .just/lib/" <<<"$out" \
		|| problems+="insufficiency message missing; "
	grep -qE '^[[:space:]]*\.just/\*\*[[:space:]]+linguist-vendored' "$ws/.gitattributes" \
		|| problems+=".just/** line not appended; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# The charter guard: manifest entries outside the clean_template
# removal set are reported and never touched, even after y - and the
# run exits nonzero while they remain.
test_charter_refusal() {
	local ws out rc=0 problems=""
	local label="out-of-charter manifest entries reported, never touched"

	ws=$(mktemp -d -t reclean_charter.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		double-star repointed clean hostile
	touch "$ws/.just/CHECKSUMS.json"
	printf '# README of the derived repo\n' >"$ws/README.md"

	out=$(run_reclean "$ws" "y") || rc=$?

	[[ $rc -eq 1 ]] || problems+="exit code $rc (want 1); "
	grep -q "outside the clean_template removal charter" <<<"$out" \
		|| problems+="charter message missing; "
	[[ -e "$ws/README.md" ]] || problems+="README.md was removed despite the charter; "
	[[ -e "/etc/hosts" ]] || problems+="/etc/hosts was removed despite the charter; "
	[[ ! -e "$ws/.just/CHECKSUMS.json" ]] \
		|| problems+=".just/CHECKSUMS.json was NOT removed despite being in charter; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# Negated vendored lines (-linguist-vendored, linguist-vendored=false)
# must not read as vendored - the anchored pattern flags them, and
# the fix appends the real line.
test_negated_vendored_lines_flagged() {
	local ws out rc=0 problems=""
	local label="negated vendored lines flagged and supplemented"

	ws=$(mktemp -d -t reclean_negate.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		negated repointed clean

	out=$(run_reclean "$ws" "y") || rc=$?

	[[ $rc -eq 0 ]] || problems+="exit code $rc (want 0); "
	grep -q "not marked linguist-vendored" <<<"$out" \
		|| problems+="missing-attribute finding missing; "
	if grep -q "already marked linguist-vendored" <<<"$out"; then
		problems+="negated lines read as vendored; "
	fi
	grep -qE '^[[:space:]]*\.just/\*\*[[:space:]]+linguist-vendored([[:space:]]|$)' "$ws/.gitattributes" \
		|| problems+=".just/** line not appended; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A leading-slash vendored pattern (/.just/** linguist-vendored,
# #492) is directory-anchored exactly like .just/**, so the audit
# reads it as vendored: a clean fork stays clean.
test_leading_slash_vendored_clean() {
	local ws out rc=0 problems=""
	local label="leading-slash vendored line: reads as vendored, clean stays clean"

	ws=$(mktemp -d -t reclean_slashclean.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		leading-slash repointed clean

	out=$(run_reclean "$ws" "") || rc=$?

	[[ $rc -eq 0 ]] || problems+="exit code $rc (want 0); "
	grep -q "Clean - no template debris found" <<<"$out" \
		|| problems+="clean message missing; "
	if grep -q "not marked linguist-vendored" <<<"$out"; then
		problems+="leading-slash line flagged as unvendored; "
	fi

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# The same leading-slash line during a fix: vendored_ok reads as
# true, so y-fixing other debris must not append a redundant
# .just/** line.
test_leading_slash_vendored_no_duplicate() {
	local ws out count rc=0 problems=""
	local label="leading-slash vendored line: y-fix appends no duplicate"

	ws=$(mktemp -d -t reclean_slashfix.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		leading-slash stale stale
	seed_debris "$ws"

	out=$(run_reclean "$ws" "y") || rc=$?

	[[ $rc -eq 0 ]] || problems+="exit code $rc (want 0); "
	count=$(grep -cE '^[[:space:]]*/?\.just/\*\*[[:space:]]+linguist-vendored([[:space:]]|$)' "$ws/.gitattributes")
	[[ "$count" -eq 1 ]] \
		|| problems+="vendored line appears $count times (want 1); "
	if grep -q "marked .just/\*\* linguist-vendored in .gitattributes" <<<"$out"; then
		problems+="a duplicate vendored line was appended; "
	fi

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A leading-slash single-star line (/.just/*, #492) carries the same
# fnmatch insufficiency as .just/*: flagged, and the fix appends the
# canonical slash-less ** form alongside it.
test_leading_slash_single_star_upgraded() {
	local ws out rc=0 problems=""
	local label="leading-slash single-star vendored line flagged and upgraded"

	ws=$(mktemp -d -t reclean_slashstar.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		leading-slash-single-star repointed clean

	out=$(run_reclean "$ws" "y") || rc=$?

	[[ $rc -eq 0 ]] || problems+="exit code $rc (want 0); "
	grep -q "misses .just/lib/" <<<"$out" \
		|| problems+="insufficiency message missing; "
	if grep -q "not marked linguist-vendored" <<<"$out"; then
		problems+="leading-slash single-star read as fully unvendored; "
	fi
	grep -qE '^[[:space:]]*\.just/\*\*[[:space:]]+linguist-vendored' "$ws/.gitattributes" \
		|| problems+="canonical .just/** line not appended; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# Directory entries from a hostile or drifted manifest: a directory
# outside the explicit allowlist (.just/lib would take the sync
# machinery with it) and a trailing-slash subtree (.github/) are
# declined and never touched, while in-charter file debris still gets
# fixed.
test_directory_outside_allowlist_untouched() {
	local ws out rc=0 problems=""
	local label="out-of-allowlist directories reported, never rm -rf'd"

	ws=$(mktemp -d -t reclean_dirs.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		double-star repointed clean hostile_dirs
	touch "$ws/.just/CHECKSUMS.json"

	out=$(run_reclean "$ws" "y") || rc=$?

	[[ $rc -eq 1 ]] || problems+="exit code $rc (want 1); "
	grep -q "directory outside the removal allowlist" <<<"$out" \
		|| problems+="allowlist message missing; "
	grep -q "outside the clean_template removal charter" <<<"$out" \
		|| problems+="trailing-slash entry not charter-declined; "
	[[ -e "$ws/.just/lib/common.sh" ]] \
		|| problems+=".just/lib was rm -rf'd despite the allowlist; "
	[[ -e "$ws/.github/SUPPORT.md" ]] \
		|| problems+=".github tree was removed via trailing-slash entry; "
	[[ ! -e "$ws/.just/CHECKSUMS.json" ]] \
		|| problems+="in-charter file debris was NOT removed; "
	grep -q "entry/entries declined" <<<"$out" \
		|| problems+="declined-count summary missing; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A derived repo whose .repo.toml merely mentions the template in a
# comment must not be refused as template-repo - the guard matches the
# [urls] values (or the origin remote), not prose.
test_comment_mentioning_template_proceeds() {
	local ws out rc=0 problems=""
	local label=".repo.toml comment mentioning the template: audit proceeds"

	ws=$(mktemp -d -t reclean_comment.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		double-star repointed clean
	printf '# forked from fini-net/template-repo - keep that link in the docs\n' >>"$ws/.repo.toml"

	out=$(run_reclean "$ws" "") || rc=$?

	[[ $rc -eq 0 ]] || problems+="exit code $rc (want 0); "
	if grep -q "reclean is only for derived repos" <<<"$out"; then
		problems+="prose mention refused the audit; "
	fi
	grep -q "Clean - no template debris found" <<<"$out" \
		|| problems+="audit did not run to a clean result; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A dangling symlink at a cleaned path is debris - [[ -e ]] misses it,
# so the audit's -L arm must catch it and rm -f must remove the link
# itself without following it.
test_dangling_symlink_removed() {
	local ws out rc=0 problems=""
	local label="dangling symlink at a cleaned path: reported and removed"

	ws=$(mktemp -d -t reclean_dangling.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		double-star repointed clean
	ln -s /nonexistent-target-elsewhere "$ws/.just/testing.just"

	out=$(run_reclean "$ws" "y") || rc=$?

	[[ $rc -eq 0 ]] || problems+="exit code $rc (want 0); "
	[[ ! -L "$ws/.just/testing.just" ]] \
		|| problems+="dangling symlink left behind; "
	[[ ! -e "$ws/.just/testing.just" ]] \
		|| problems+="link removal followed the target; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A symlinked parent makes rm act outside the repo: an entry that
# resolves through a symlinked directory is declined and never touched.
test_symlinked_parent_declined() {
	local ws out rc=0 problems=""
	local label="entry under a symlinked parent: declined, never touched"

	ws=$(mktemp -d -t reclean_symparent.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		double-star repointed clean
	# docs -> scratch target; the manifest entry resolves through it
	mkdir -p "$ws/scratch-dir"
	ln -s scratch-dir "$ws/docs"
	printf 'fixture\n' >"$ws/scratch-dir/innocent.png"
	cat >"$ws/manifest.json" <<'EOF'
{
	"schema_version": "1.0",
	"cleaned_files": [
		"docs/innocent.png"
	]
}
EOF

	out=$(run_reclean "$ws" "y") || rc=$?

	[[ $rc -eq 1 ]] || problems+="exit code $rc (want 1); "
	grep -q "parent directory is a symlink" <<<"$out" \
		|| problems+="symlink-parent message missing; "
	[[ -e "$ws/scratch-dir/innocent.png" ]] \
		|| problems+="file behind the symlink was removed; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# The anchored import patterns only touch lines that start with
# `import` and name the template's own .just/testing.just /
# .just/clean-template.just paths: a user's own similarly-named
# import and a comment line that merely mentions the template module
# survive the fix alongside a real stale import being stripped.
test_user_imports_survive() {
	local ws out rc=0 problems=""
	local label="user import lines and comments survive the strip"

	ws=$(mktemp -d -t reclean_userimport.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		double-star repointed stale
	touch "$ws/my-testing.just"
	cat >"$ws/justfile" <<'EOF'
import 'my-testing.just'
# the template used to import .just/testing.just here
import? '.just/testing.just'
import '.just/template-sync.just'
EOF
	touch "$ws/.just/CHECKSUMS.json"

	out=$(run_reclean "$ws" "y") || rc=$?

	[[ $rc -eq 0 ]] || problems+="exit code $rc (want 0); "
	grep -q "import 'my-testing.just'" "$ws/justfile" \
		|| problems+="user's own import was stripped; "
	grep -q "the template used to import" "$ws/justfile" \
		|| problems+="comment line was stripped; "
	if grep -qE "^[[:space:]]*import.*\.just/testing\.just" "$ws/justfile"; then
		problems+="stale template import not stripped; "
	fi
	[[ ! -e "$ws/.just/CHECKSUMS.json" ]] \
		|| problems+=".just/CHECKSUMS.json left behind; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# In template-repo the removal set is the product, so a
# template-shaped .repo.toml gets the informational refusal.
test_template_repo_refused() {
	local ws out rc=0 problems=""
	local label="template-repo .repo.toml: informational refusal, exit 0"

	ws=$(mktemp -d -t reclean_tmpl.XXXXXX)
	build_workspace "$ws" 'https://github.com/fini-net/template-repo.git' \
		double-star repointed clean
	sed -i.tmp 's|other-org/derived-repo|fini-net/template-repo|g' "$ws/.repo.toml"
	rm -f "$ws/.repo.toml.tmp"

	out=$(run_reclean "$ws" "") || rc=$?

	[[ $rc -eq 0 ]] || problems+="exit code $rc (want 0); "
	grep -q "reclean is only for derived repos" <<<"$out" \
		|| problems+="refusal message missing; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A missing manifest path argument is an error, not an audit against
# nothing.
test_missing_manifest_errors() {
	local ws out rc=0 problems=""
	local label="missing manifest path argument errors, exits 1"

	ws=$(mktemp -d -t reclean_missing.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		double-star repointed clean
	rm -f "$ws/manifest.json"

	out=$(run_reclean "$ws" "") || rc=$?

	[[ $rc -eq 1 ]] || problems+="exit code $rc (want 1); "
	grep -q "manifest file not found" <<<"$out" \
		|| problems+="error message missing; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A fork without .github/SUPPORT.md skips that audit without failing
# the run.
test_missing_support_skipped() {
	local ws out rc=0 problems=""
	local label="missing SUPPORT.md: skipped, audit still clean"

	ws=$(mktemp -d -t reclean_nosupport.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		double-star repointed clean
	rm -f "$ws/.github/SUPPORT.md"

	out=$(run_reclean "$ws" "") || rc=$?

	[[ $rc -eq 0 ]] || problems+="exit code $rc (want 0); "
	grep -q "nothing to audit" <<<"$out" \
		|| problems+="skip message missing; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

# A second argument that is not the `each` token is a typo that would
# otherwise leave the audit all-or-nothing - error loudly instead.
# Also covers `each` as the first argument with a stray second token,
# which fails fast before any manifest fetch.
test_unknown_option_errors() {
	local ws out rc=0 problems=""
	local label="unknown option argument errors, exits 1"

	ws=$(mktemp -d -t reclean_badarg.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		double-star repointed clean

	out=$(run_reclean "$ws" "" "manifest.json ecah") || rc=$?

	[[ $rc -eq 1 ]] || problems+="exit code $rc (want 1); "
	grep -q "unknown option: ecah" <<<"$out" \
		|| problems+="error message missing; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"

	ws=$(mktemp -d -t reclean_badarg2.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		double-star repointed clean
	problems=""
	rc=0
	out=$(run_reclean "$ws" "" "each manifest.json") || rc=$?

	[[ $rc -eq 1 ]] || problems+="exit code $rc (want 1); "
	grep -q "unknown option: manifest.json" <<<"$out" \
		|| problems+="first-slot-each error message missing; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"

	# A dash-prefixed argument is someone reaching for a flag-style
	# option that does not exist - the error hints at `each`
	ws=$(mktemp -d -t reclean_dasheach.XXXXXX)
	build_workspace "$ws" 'https://github.com/other-org/derived-repo.git' \
		double-star repointed clean
	problems=""
	rc=0
	out=$(run_reclean "$ws" "" "--each") || rc=$?

	[[ $rc -eq 1 ]] || problems+="exit code $rc (want 1); "
	grep -q "manifest file not found: --each" <<<"$out" \
		|| problems+="dash-arg error message missing; "
	grep -q "dash-style options do not exist" <<<"$out" \
		|| problems+="dash-arg hint missing; "

	report_case "$label" "$problems" "$out"
	rm -rf "$ws"
}

main() {
	echo -e "${BLUE}Running reclean tests...${NORMAL}"
	echo

	test_validate_cleaned_path

	if recipe_tools_available; then
		test_clean_fork
		test_fix_on_yes
		test_refusal_on_no
		test_each_mode_all_yes
		test_each_mode_selective
		test_each_mode_all_no
		test_each_mode_eof_is_no
		test_duplicate_import_deduped
		test_crlf_import_stripped
		test_single_star_upgraded
		test_negated_vendored_lines_flagged
		test_leading_slash_vendored_clean
		test_leading_slash_vendored_no_duplicate
		test_leading_slash_single_star_upgraded
		test_directory_outside_allowlist_untouched
		test_comment_mentioning_template_proceeds
		test_dangling_symlink_removed
		test_symlinked_parent_declined
		test_user_imports_survive
		test_charter_refusal
		test_template_repo_refused
		test_missing_manifest_errors
		test_missing_support_skipped
		test_unknown_option_errors
	else
		echo -e "${YELLOW}Skipping recipe-mode tests (need just, jq, and git on PATH)${NORMAL}"
		((skipped += 1))
	fi

	echo
	echo -e "Results: ${GREEN}$passed passed${NORMAL}, ${RED}$failed failed${NORMAL}, ${YELLOW}$skipped skipped${NORMAL}"

	if [[ $failed -gt 0 ]]; then
		exit 1
	fi
}

main "$@"
