#!/usr/bin/env bash
# Merge kcov Cobertura reports and credit sandboxed copies to their
# source files (#514).
#
# Usage: coverage_remap.sh [--lib DIR] [--require NAME]... OUT IN.xml [IN.xml...]
#
# Several test suites drive their subject through a copy at another
# path: template_sync_test.sh runs template_update.sh as a sed-pinned
# $workspace/test_update.sh, and the generate_checksums.sh self-tests
# and recipe-mode sandboxes copy .just/lib scripts into scratch repos.
# kcov records those hits under the temporary path, so a report scoped
# to the repo's .just/lib showed 0% for scripts the suites exercise.
#
# This script reads kcov's per-suite reports (not the kcov --merge
# output: the merge rebuilds from kcov's binary metadata and drops a
# file whose temp directory is gone, which every sandbox copy's is by
# then) and writes one Cobertura report where every class is a file in
# DIR (default: this script's directory):
#
#   - a file named test_update.sh is template_update.sh (the
#     run_update_test copy)
#   - a file in any directory ending in /.just/lib whose name is a
#     non-test file in DIR is that file (repo files and sandbox copies)
#   - anything else is out of scope and dropped
#
# Hits are summed per line across every input, the valid lines are the
# union, and the rates are recomputed. Line numbers carry over because
# every copy the harnesses make is either verbatim or edited one line
# for one line (the MANIFEST_FILE pin, the CLEANED_FILES typo sed -
# both carry a comment saying so in template_sync_test.sh). --require
# catches a mapping that stops matching, not a skewed one, so that
# one-for-one rule is the contract.
#
# --require NAME is the drift guard: the script fails, naming NAME,
# when NAME has no covered line after the remap. If the harnesses ever
# stage their copies in a shape the mapping misses, the recipe says so
# instead of quietly reporting 0% again.
#
# A mapped line past the end of its source file is refused too: it
# means a copy grew, so its hits no longer line up. On either failure
# the report goes to OUT.rejected, never OUT.
#
# Exit codes: 0 success, 1 a guard refused the report, 2 usage or
# input error.
set -euo pipefail

usage() {
	echo "Usage: $0 [--lib DIR] [--require NAME]... OUT IN.xml [IN.xml...]" >&2
	exit 2
}

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REQUIRES=()
while [[ $# -gt 0 ]]; do
	case "$1" in
		--lib)
			[[ $# -ge 2 ]] || usage
			LIB_DIR="$2"
			shift 2
			;;
		--require)
			[[ $# -ge 2 && -n "$2" ]] || usage
			REQUIRES+=("$2")
			shift 2
			;;
		--)
			shift
			break
			;;
		-*)
			echo "Error: unknown option: $1" >&2
			usage
			;;
		*)
			break
			;;
	esac
done

[[ $# -ge 2 ]] || usage
OUT="$1"
shift

if [[ ! -d "$LIB_DIR" ]]; then
	echo "Error: library directory not found: $LIB_DIR" >&2
	exit 2
fi
LIB_DIR="$(cd "$LIB_DIR" && pwd)"

for input in "$@"; do
	if [[ ! -f "$input" ]]; then
		echo "Error: input report not found: $input" >&2
		exit 2
	fi
done

# The files a class may be credited to: everything in DIR except the
# test harnesses, which the report leaves out on purpose. Newline
# separated, so a name with a space survives the awk split. It reaches
# awk through the environment: -v rejects a newline in BSD awk and
# would escape-process a backslash
known=""
for path in "$LIB_DIR"/*; do
	[[ -f "$path" ]] || continue
	name="${path##*/}"
	[[ "$name" == *_test.sh ]] && continue
	known+="$name"$'\n'
done

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Stage 1: one "name<TAB>line<TAB>hits" record per mapped line. kcov
# writes one <source> per report and filenames relative to it (an
# absolute filename is taken as is)
REMAP_KNOWN="$known" awk '
	BEGIN {
		n = split(ENVIRON["REMAP_KNOWN"], list, "\n")
		for (i = 1; i <= n; i++) ok[list[i]] = 1
	}
	FNR == 1 { source = ""; mapped = "" }
	/<source>/ {
		s = $0
		sub(/.*<source>/, "", s)
		sub(/<\/source>.*/, "", s)
		source = s
		next
	}
	/<class / {
		mapped = ""
		f = $0
		if (!match(f, /filename="[^"]*"/)) next
		f = substr(f, RSTART + 10, RLENGTH - 11)
		full = (substr(f, 1, 1) == "/") ? f : source f
		base = full
		sub(/.*\//, "", base)
		dir = substr(full, 1, length(full) - length(base) - 1)
		if (base == "test_update.sh") {
			mapped = "template_update.sh"
		} else if (dir ~ /\/\.just\/lib$/ && (base in ok)) {
			mapped = base
		}
		next
	}
	/<\/class>/ { mapped = ""; next }
	/<line / && mapped != "" {
		l = $0
		if (!match(l, /number="[0-9]+"/)) next
		num = substr(l, RSTART + 8, RLENGTH - 9)
		h = 0
		if (match(l, /hits="[0-9]+"/)) h = substr(l, RSTART + 6, RLENGTH - 7)
		printf "%s\t%s\t%s\n", mapped, num, h
	}
' "$@" >"$work/records.tsv"

if [[ ! -s "$work/records.tsv" ]]; then
	echo "Error: no in-scope coverage lines in the input report(s) - is this kcov Cobertura output?" >&2
	exit 2
fi

# Stage 2: sum hits per (file, line), then write the report with the
# rates recomputed from the merged lines. summary.tsv carries
# "name<TAB>covered<TAB>valid<TAB>last line" for the guards below
LC_ALL=C sort -t "$(printf '\t')" -k1,1 -k2,2n "$work/records.tsv" \
	| awk -F '\t' -v src="$LIB_DIR/" -v summary="$work/summary.tsv" -v stamp="$(date +%s)" '
	function rate(c, v) { return (v > 0) ? sprintf("%.3f", c / v) : "1.000" }
	{
		key = $1 SUBSEP $2
		if (!(key in hits)) {
			order[++n] = key
			if (!($1 in seen)) { seen[$1] = 1; files[++nf] = $1 }
		}
		hits[key] += $3
	}
	END {
		for (i = 1; i <= n; i++) {
			split(order[i], kv, SUBSEP)
			valid[kv[1]]++
			if (kv[2] + 0 > maxl[kv[1]] + 0) maxl[kv[1]] = kv[2] + 0
			if (hits[order[i]] > 0) covered[kv[1]]++
		}
		tc = 0; tv = 0
		for (j = 1; j <= nf; j++) { tc += covered[files[j]]; tv += valid[files[j]] }
		print "<?xml version=\"1.0\" ?>"
		print "<!DOCTYPE coverage SYSTEM '\''http://cobertura.sourceforge.net/xml/coverage-04.dtd'\''>"
		printf "<coverage line-rate=\"%s\" lines-covered=\"%d\" lines-valid=\"%d\" branch-rate=\"1.0\" branches-covered=\"0\" branches-valid=\"0\" complexity=\"1.0\" version=\"1.9\" timestamp=\"%s\">\n", rate(tc, tv), tc, tv, stamp
		print "\t<sources>"
		printf "\t\t<source>%s</source>\n", src
		print "\t</sources>"
		print "\t<packages>"
		printf "\t\t<package name=\"\" line-rate=\"%s\" lines-covered=\"%d\" lines-valid=\"%d\" branch-rate=\"1.0\" complexity=\"1.0\">\n", rate(tc, tv), tc, tv
		print "\t\t\t<classes>"
		k = 1
		for (j = 1; j <= nf; j++) {
			f = files[j]
			cname = f
			gsub(/[^A-Za-z0-9]/, "_", cname)
			printf "\t\t\t\t<class name=\"%s\" filename=\"%s\" branch-rate=\"1.0\" complexity=\"1.0\" line-rate=\"%s\">\n", cname, f, rate(covered[f], valid[f])
			print "\t\t\t\t\t<lines>"
			for (; k <= n; k++) {
				split(order[k], kv, SUBSEP)
				if (kv[1] != f) break
				printf "\t\t\t\t\t\t<line number=\"%d\" hits=\"%d\"/>\n", kv[2], hits[order[k]]
			}
			print "\t\t\t\t\t</lines>"
			print "\t\t\t\t</class>"
			printf "%s\t%d\t%d\t%d\n", f, covered[f], valid[f], maxl[f] > summary
		}
		print "\t\t\t</classes>"
		print "\t\t</package>"
		print "\t</packages>"
		print "</coverage>"
	}' >"$work/out.xml"

# Guards. Either failure leaves the report at OUT.rejected instead of
# OUT, so nothing downstream can pick up a report the guards refused,
# and the bad report is still there to read
failed=0

# Line bound: a mapped line past the end of its source file means a
# copy grew relative to the source, so its hits are skewed. This
# catches a harness edit that adds lines; one that swaps a line in
# place stays the one-for-one contract above
while IFS=$'\t' read -r name _ _ last; do
	src_lines="$(awk 'END { print NR }' "$LIB_DIR/$name")"
	if [[ "$last" -gt "$src_lines" ]]; then
		echo "Error: $name has coverage on line $last, but the source file has $src_lines lines - a sandboxed copy no longer lines up with it (see #514)" >&2
		failed=1
	fi
done <"$work/summary.tsv"

# Drift guard: every --require file must show covered lines
for name in ${REQUIRES[@]+"${REQUIRES[@]}"}; do
	covered="$(awk -F '\t' -v f="$name" '$1 == f { print $2 }' "$work/summary.tsv")"
	if [[ -z "$covered" || "$covered" -eq 0 ]]; then
		echo "Error: $name has no covered lines after the remap - the test harness no longer stages its copy in a shape coverage_remap.sh maps (see #514)" >&2
		failed=1
	fi
done

if [[ "$failed" -ne 0 ]]; then
	rm -f "$OUT"
	mv "$work/out.xml" "$OUT.rejected"
	echo "Report left at $OUT.rejected" >&2
	exit 1
fi

mv "$work/out.xml" "$OUT"
