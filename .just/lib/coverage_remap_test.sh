#!/usr/bin/env bash
# Test suite for coverage_remap.sh, which merges kcov's per-suite
# Cobertura reports and credits sandboxed copies to their source files
# (#514).
#
# The inputs are small Cobertura documents in kcov's own layout (one
# <source>, filenames relative to it), written by heredoc into a
# scratch directory together with a fake .just/lib to map onto. Cases:
#
#   - a repo file passes through, rebased onto the --lib directory
#   - a test_update.sh copy merges into template_update.sh: hits summed
#     per line, valid lines unioned, rates recomputed
#   - a */.just/lib/<name> sandbox copy maps to <name>
#   - a path outside .just/lib, a name not in the library, and a
#     *_test.sh harness are all dropped
#   - an absolute filename is taken as is
#   - two input reports merge into one
#   - --require passes when the file has covered lines and fails,
#     naming the file, when it has none or is absent
#   - usage errors and a report with nothing in scope exit 2
set -euo pipefail

# Color codes
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly BLUE='\033[0;34m'
readonly NORMAL='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly SCRIPT_DIR
readonly REMAP="$SCRIPT_DIR/coverage_remap.sh"

passed=0
failed=0

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT

# The library the remap credits: three production files and a harness
lib="$root/repo/.just/lib"
mkdir -p "$lib"
# 20 lines each, so every fixture line number is inside the source (the
# line-bound guard refuses one past the end)
for f in template_update.sh common.sh generate_checksums.sh common_test.sh "has space.sh"; do
	seq 1 20 >"$lib/$f"
done

# report FILE SOURCE CLASS...: write a kcov-shaped report. Each CLASS
# is "filename|line:hits,line:hits"
report_xml() {
	local file="$1" source="$2"
	shift 2
	{
		echo '<?xml version="1.0" ?>'
		echo "<!DOCTYPE coverage SYSTEM 'http://cobertura.sourceforge.net/xml/coverage-04.dtd'>"
		echo '<coverage line-rate="0.000" lines-covered="0" lines-valid="0" branch-rate="1.0" branches-covered="0" branches-valid="0" complexity="1.0" version="1.9" timestamp="1">'
		echo '	<sources>'
		echo "		<source>$source</source>"
		echo '	</sources>'
		echo '	<packages>'
		echo '		<package name="suite_sh" line-rate="0.000" lines-covered="0" lines-valid="0" branch-rate="1.0" complexity="1.0">'
		echo '			<classes>'
		local spec fname pairs pair i=0
		for spec in "$@"; do
			fname="${spec%%|*}"
			pairs="${spec#*|}"
			echo "				<class name=\"c_$i\" filename=\"$fname\" branch-rate=\"1.0\" complexity=\"1.0\" line-rate=\"0.000\">"
			echo '					<lines>'
			IFS=',' read -ra pair <<<"$pairs"
			local p
			for p in "${pair[@]}"; do
				echo "						<line number=\"${p%%:*}\" hits=\"${p#*:}\"/>"
			done
			echo '					</lines>'
			echo '				</class>'
			i=$((i + 1))
		done
		echo '			</classes>'
		echo '		</package>'
		echo '	</packages>'
		echo '</coverage>'
	} >"$file"
}

# run_remap ARGS...: sets rc and out (combined output); the report
# lands at $root/out.xml, or $root/out.xml.rejected when a guard fails
run_remap() {
	rm -f "$root/out.xml" "$root/out.xml.rejected"
	rc=0
	out=$("$REMAP" --lib "$lib" "$@" 2>&1) || rc=$?
}

reasons=()
want_rc() {
	[[ "$rc" -eq "$1" ]] || reasons+=("exit $rc, want $1")
}
want_xml() {
	grep -qF -- "$1" "$root/out.xml" 2>/dev/null || reasons+=("report lacks: $1")
}
want_no_xml() {
	! grep -qF -- "$1" "$root/out.xml" 2>/dev/null || reasons+=("report should not contain: $1")
}
want_out() {
	grep -qF -- "$1" <<<"$out" || reasons+=("output lacks: $1")
}
# the line entries of one class, as "number:hits" words
class_lines() {
	awk -v f="$1" '
		/<class / { inside = index($0, "filename=\"" f "\"") > 0; next }
		/<\/class>/ { inside = 0 }
		inside && /<line / {
			match($0, /number="[0-9]+"/); n = substr($0, RSTART + 8, RLENGTH - 9)
			match($0, /hits="[0-9]+"/); h = substr($0, RSTART + 6, RLENGTH - 7)
			printf "%s:%s ", n, h
		}' "$root/out.xml"
}
want_lines() {
	local got
	got="$(class_lines "$1")"
	[[ "${got% }" == "$2" ]] || reasons+=("$1 lines are '${got% }', want '$2'")
}
check() {
	if [[ ${#reasons[@]} -eq 0 ]]; then
		echo -e "${GREEN}✓${NORMAL} $1"
		((passed += 1))
	else
		echo -e "${RED}✗${NORMAL} $1"
		local r
		for r in "${reasons[@]}"; do
			echo "    $r"
		done
		echo "    output was: $out"
		((failed += 1))
	fi
	reasons=()
}

echo -e "${BLUE}coverage_remap.sh${NORMAL}"

# kcov writes the common prefix of every recorded path as <source>
report_xml "$root/a.xml" "$root/" \
	"repo/.just/lib/common.sh|2:1,3:0"
run_remap "$root/out.xml" "$root/a.xml"
want_rc 0
want_xml "<source>$lib/</source>"
want_xml 'filename="common.sh"'
want_xml 'line-rate="0.500"'
want_lines common.sh "2:1 3:0"
check "a repo file passes through, rebased onto the library directory"

report_xml "$root/a.xml" "/" \
	"repo/.just/lib/template_update.sh|2:0,3:0,4:0" \
	"tmp/tmp.AbC/test_update.sh|2:1,3:0,9:2" \
	"var/folders/x/T/tmp.DeF/test_update.sh|3:4"
run_remap "$root/out.xml" "$root/a.xml"
want_rc 0
want_lines template_update.sh "2:1 3:4 4:0 9:2"
want_no_xml "test_update.sh"
want_xml '<coverage line-rate="0.750" lines-covered="3" lines-valid="4"'
check "test_update.sh copies merge into template_update.sh (hits summed, lines unioned)"

report_xml "$root/a.xml" "/private/" \
	"var/folders/x/T/tmp.GhI/in_sync/.just/lib/generate_checksums.sh|10:1,11:1" \
	"var/folders/x/T/tmp.GhI/in_sync/.just/lib/common.sh|5:3"
run_remap "$root/out.xml" "$root/a.xml"
want_rc 0
want_lines generate_checksums.sh "10:1 11:1"
want_lines common.sh "5:3"
want_no_xml "tmp.GhI"
check "*/.just/lib/<name> sandbox copies map to <name>"

report_xml "$root/a.xml" "/" \
	"repo/.just/lib/common.sh|1:1" \
	"tmp/x/scripts/common.sh|2:1" \
	"tmp/x/.just/lib/stranger.sh|3:1" \
	"tmp/x/.just/lib/common_test.sh|4:1" \
	"repo/.just/lib/common_test.sh|5:1" \
	"tmp/x/.just/library/common.sh|6:1"
run_remap "$root/out.xml" "$root/a.xml"
want_rc 0
want_lines common.sh "1:1"
want_no_xml "stranger.sh"
want_no_xml "common_test.sh"
want_xml 'lines-valid="1"'
check "out-of-scope paths, unknown names and test harnesses are dropped"

report_xml "$root/a.xml" "/ignored/" \
	"$lib/common.sh|7:2"
run_remap "$root/out.xml" "$root/a.xml"
want_rc 0
want_lines common.sh "7:2"
check "an absolute filename is taken as is"

report_xml "$root/a.xml" "/" \
	"tmp/x/.just/lib/has space.sh|4:1" \
	"tmp/x/.just/lib/space.sh|5:1"
run_remap "$root/out.xml" "$root/a.xml"
want_rc 0
want_lines "has space.sh" "4:1"
want_no_xml 'filename="space.sh"'
check "a library name with a space maps whole, and its halves do not"

report_xml "$root/a.xml" "/" \
	"repo/.just/lib/common.sh|1:1,2:0"
report_xml "$root/b.xml" "/" \
	"repo/.just/lib/common.sh|2:5,3:0" \
	"tmp/y/test_update.sh|8:1"
run_remap "$root/out.xml" "$root/a.xml" "$root/b.xml"
want_rc 0
want_lines common.sh "1:1 2:5 3:0"
want_lines template_update.sh "8:1"
want_xml '<package name="" line-rate="0.750" lines-covered="3" lines-valid="4"'
check "two input reports merge into one"

report_xml "$root/a.xml" "/" \
	"tmp/y/test_update.sh|8:1" \
	"repo/.just/lib/common.sh|1:0"
run_remap --require template_update.sh "$root/out.xml" "$root/a.xml"
want_rc 0
run_remap --require template_update.sh --require common.sh "$root/out.xml" "$root/a.xml"
want_rc 1
want_out "Error: common.sh has no covered lines after the remap"
[[ ! -e "$root/out.xml" ]] || reasons+=("a refused report must not be left at OUT")
grep -qF 'filename="common.sh"' "$root/out.xml.rejected" 2>/dev/null \
	|| reasons+=("a refused report must be kept at OUT.rejected")
run_remap --require generate_checksums.sh "$root/out.xml" "$root/a.xml"
want_rc 1
want_out "Error: generate_checksums.sh has no covered lines after the remap"
check "--require passes on covered lines, fails on none or absent (report moved to OUT.rejected)"

report_xml "$root/a.xml" "/" \
	"repo/.just/lib/common.sh|20:1" \
	"tmp/y/test_update.sh|3:1,21:1"
run_remap "$root/out.xml" "$root/a.xml"
want_rc 1
want_out "Error: template_update.sh has coverage on line 21, but the source file has 20 lines"
want_out "Report left at $root/out.xml.rejected"
[[ ! -e "$root/out.xml" ]] || reasons+=("a refused report must not be left at OUT")
check "a mapped line past the end of the source is refused (last line itself is fine)"

run_remap
want_rc 2
want_out "Usage:"
run_remap "$root/out.xml"
want_rc 2
run_remap --bogus "$root/out.xml" "$root/a.xml"
want_rc 2
want_out "unknown option: --bogus"
run_remap "$root/out.xml" "$root/missing.xml"
want_rc 2
want_out "input report not found"
report_xml "$root/a.xml" "/" "tmp/z/other.sh|1:1"
run_remap "$root/out.xml" "$root/a.xml"
want_rc 2
want_out "no in-scope coverage lines"
check "usage errors and empty-scope reports exit 2"

echo ""
echo -e "Results: ${GREEN}$passed passed${NORMAL}, ${RED}$failed failed${NORMAL}"
[[ $failed -eq 0 ]]
