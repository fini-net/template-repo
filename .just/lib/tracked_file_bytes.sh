#!/usr/bin/env bash
# Check that every CHECKSUMS-tracked file is byte-stable under the
# pre-commit-hooks fixers (#498, #513).
#
# Usage: tracked_file_bytes.sh MANIFEST
#
# Derived repos often run the pre-commit-hooks fixers
# (trailing-whitespace, end-of-file-fixer). When one rewrites a synced
# file at commit time, the committed bytes match no CHECKSUMS.json
# entry, and update_from_template skips that file as "locally modified"
# from then on. A tracked file must therefore be a no-op for both hooks:
#   - trailing-whitespace strips the end of every line (line.rstrip()),
#     so no line may end in whitespace. A CR counts: rstrip() removes
#     it, so a CRLF file fails on every line
#   - end-of-file-fixer trims the file to exactly one final newline, so
#     the last line must be newline-terminated and must not be blank,
#     and a file that is nothing but a newline gets emptied
# An empty file is a no-op for both hooks and passes.
#
# The files checked are the manifest's .files keys plus its .hooks keys
# (#511 - hooks_install verifies the downloaded hook against them, so
# they ship byte-for-byte too), as paths relative to the current
# directory. Test fixtures are not CHECKSUMS-tracked, so a fixture that
# needs trailing blanks on purpose is out of scope here.
#
# Findings print as GitHub annotations under Actions (GITHUB_ACTIONS=true)
# and as "path: message" lines otherwise, so the check also runs by hand
# before a push.
#
# Exit codes: 0 every file is stable, 1 at least one file would be
# rewritten, 2 usage error, missing manifest or missing jq.
set -euo pipefail

if [[ $# -ne 1 ]]; then
	echo "Usage: $0 MANIFEST" >&2
	exit 2
fi
MANIFEST="$1"

if [[ ! -f "$MANIFEST" ]]; then
	echo "Error: manifest not found: $MANIFEST" >&2
	exit 2
fi
if ! command -v jq &>/dev/null; then
	echo "Error: jq is required" >&2
	exit 2
fi

annotate=false
[[ "${GITHUB_ACTIONS:-}" == "true" ]] && annotate=true

# GitHub workflow commands need %, CR and LF escaped in the message,
# plus : and , in a property value such as file=
escape_data() {
	local s="${1//%/%25}"
	s="${s//$'\r'/%0D}"
	printf '%s' "${s//$'\n'/%0A}"
}
escape_property() {
	local s
	s="$(escape_data "$1")"
	s="${s//:/%3A}"
	printf '%s' "${s//,/%2C}"
}

# One finding for one file
finding() {
	if [[ "$annotate" == true ]]; then
		echo "::error file=$(escape_property "$1")::$(escape_data "$2")"
	else
		echo "$1: $2"
	fi
}

if ! paths=$(jq -r '(.files, (.hooks // {})) | keys[]' "$MANIFEST"); then
	echo "Error: $MANIFEST has no readable .files object" >&2
	exit 2
fi

checked=0
failures=0
while IFS= read -r filepath; do
	[[ -n "$filepath" ]] || continue
	checked=$((checked + 1))

	if [[ ! -f "$filepath" ]]; then
		finding "$filepath" "Tracked file is missing — the manifest lists a file that is not in the checkout"
		failures=$((failures + 1))
		continue
	fi

	bad=false

	# grep exits 1 on a clean file; under pipefail that would abort the
	# script, and "clean" is the expected case
	bad_lines=$(grep -nE '[[:space:]]+$' "$filepath" | cut -d: -f1 | tr '\n' ' ' || true)
	if [[ -n "$bad_lines" ]]; then
		finding "$filepath" "Lines end in whitespace (line(s): ${bad_lines% }) — a trailing-whitespace hook would rewrite this file in derived repos; strip the trailing whitespace (a CR counts, so CRLF line endings fail every line)"
		bad=true
	fi

	# For a newline-terminated file, tail -c 1 is a lone newline and the
	# command substitution strips it, so "non-empty" means the last line
	# has no newline. A one-byte file that passes that test is a lone
	# newline, which tail -c 2 cannot tell from a normal ending
	size=$(wc -c <"$filepath" | tr -d '[:space:]')
	if [[ -n "$(tail -c 1 "$filepath")" ]]; then
		finding "$filepath" "No newline at end of file — an end-of-file-fixer hook would rewrite this file in derived repos; end the file with a single newline"
		bad=true
	elif [[ "$size" -eq 1 ]]; then
		finding "$filepath" "File is a lone newline — an end-of-file-fixer hook would empty this file in derived repos; give it content or leave it empty"
		bad=true
	elif [[ "$size" -gt 1 ]] && tail -c 2 "$filepath" | cmp -s - <(printf '\n\n'); then
		finding "$filepath" "Blank line at end of file — an end-of-file-fixer hook would rewrite this file in derived repos; end the file with a single newline"
		bad=true
	fi

	if [[ "$bad" == true ]]; then
		failures=$((failures + 1))
	fi
done <<<"$paths"

echo ""
if [[ $failures -gt 0 ]]; then
	if [[ "$annotate" == true ]]; then
		echo "::error::$failures tracked file(s) would be rewritten by pre-commit fixers"
		echo "::notice::Strip trailing whitespace and end each file with exactly one newline — see #498"
	else
		echo "$failures tracked file(s) would be rewritten by pre-commit fixers"
		echo "Strip trailing whitespace and end each file with exactly one newline — see #498"
	fi
	exit 1
fi

echo "All $checked tracked files are byte-stable under pre-commit fixers"
