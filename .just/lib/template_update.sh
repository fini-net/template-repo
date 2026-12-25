#!/usr/bin/env bash
# Core update logic for template synchronization
set -euo pipefail

# shellcheck source=.just/lib/common.sh
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

# Color constants (matching just's colors)
readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly NORMAL='\033[0m'

# The template repo and branch every URL below is built from, so the raw
# download address and the web link can never point at different repos
readonly TEMPLATE_REPO="fini-net/template-repo"
readonly TEMPLATE_BRANCH="main"
readonly TEMPLATE_URL="https://raw.githubusercontent.com/$TEMPLATE_REPO/$TEMPLATE_BRANCH"
readonly MANIFEST_URL="$TEMPLATE_URL/.just/CHECKSUMS.json"
# Assign before the readonly mark so a failed mktemp propagates under
# set -e instead of the declaration masking its exit status (SC2155).
# The assignment line below is string-matched by the fixture pin in
# template_sync_test.sh's run_update_test - keep both sides in sync.
MANIFEST_FILE=$(mktemp)
readonly MANIFEST_FILE
readonly MAX_RETRIES=3
readonly RETRY_DELAY=2
# The template's release notes, for the "What's new" summary (#517). Read
# from the network, so every line printed from it goes through
# sanitize_for_display
readonly RELEASE_NOTES_URL="$TEMPLATE_URL/.just/RELEASE_NOTES.md"
readonly RELEASE_NOTES_WEB="https://github.com/$TEMPLATE_REPO/blob/$TEMPLATE_BRANCH/.just/RELEASE_NOTES.md"
RELEASE_NOTES_FILE=""

# Counters
updated_count=0
skipped_modified_count=0
skipped_current_count=0
skipped_cleaned_count=0
downloaded_new_count=0
failed_count=0
# Current .just/lib/*.sh files whose +x bit this run restored (#508)
mode_fixed_count=0
# Cleaned-by-clean_template files still on disk, left alone (#509)
cleaned_present_count=0
# Justfile import lines (#500)
imports_added_count=0
imports_missing_count=0
# Set when this sync replaces this script itself (see note_self_update)
script_updated=false
# The version range the updated files moved through, and the files that
# arrived new, for the "What's new" summary (#517)
from_version=""
to_version=""
new_files=""

# The manifest path of this script
readonly SELF_PATH=".just/lib/template_update.sh"
# Set in the environment of the new copy a self-updating run hands off to
# (#515). A run that finds it set never hands off again, so a script that
# replaced itself on every run cannot loop
readonly HANDOFF_ENV="TEMPLATE_UPDATE_HANDOFF"
# The names just searches for, in just's order
readonly -a JUSTFILE_NAMES=(justfile Justfile .justfile)
# The root justfile this run works on: the first of JUSTFILE_NAMES present
# in the directory just runs recipes in (found by find_justfile, empty when
# there is none). clean_template and reclean edit a file named `justfile`
# only; this pass honors all three names, because a sync that cannot find
# the justfile cannot tell which modules it imports
JUSTFILE=""
# A manifest key names an importable module when it is a top-level
# .just/<name>.just file. .just/lib/* scripts are sourced by recipes, never
# imported
readonly MODULE_PATH_RE='^\.just/[^/]+\.just$'
# A module name this sync is willing to write into a justfile. The import
# line it adds quotes the name, so anything but a plain name (a quote, a
# backslash, a brace, a space...) could break or inject into a justfile, and
# validate_filepath lets a single quote through on purpose. An odd name is
# reported, never written
readonly MODULE_NAME_RE='^[A-Za-z0-9][A-Za-z0-9._-]*$'
# An import statement just accepts: column 0, `import` or `import?`, no
# whitespace required, then a quote and the rest of the line. The quote is
# any character here and checked in code, so the pattern needs no quote
# character of its own. Only paths under .just/ (with any number of leading
# ./) match
readonly JUST_IMPORT_RE='^import\??[[:space:]]*(.)(\./)*(\.just/.*)$'
# A skip marker (Claude review of #503): a column-0 justfile comment that
# says a module is left unimported on purpose, so the sync stops asking
# about it, as in
#   # update_from_template: skip .just/copilot.just
# The recipe name says which tool reads the line. Only column-0 lines count,
# the same as for imports: an indented line is recipe text. The text after
# `skip` is read by skip_marker_names, never interpolated into a pattern
readonly IMPORT_SKIP_RE='^#[[:space:]]*update_from_template:[[:space:]]*skip[[:space:]]+(.+)$'
# Set by scan_justfile_imports (#516: one read of the justfile serves every
# module). Both lists are newline-delimited with a newline on each side of
# every entry, so a membership test is a substring test for "\n<path>\n"
# (bash 3.2 has no associative arrays)
justfile_imports=$'\n'
justfile_skips=$'\n'
import_anchor_line=0
# The line ending of the justfile's anchor line: $'\r' for a CRLF justfile,
# so the lines add_justfile_imports writes match their neighbours
justfile_eol=""

# Check dependencies
check_dependencies() {
	local missing=()
	for cmd in curl jq; do
		if ! command -v "$cmd" &>/dev/null; then
			missing+=("$cmd")
		fi
	done

	if [[ ${#missing[@]} -gt 0 ]]; then
		echo -e "${RED}Error: Missing required tools: ${missing[*]}${NORMAL}" >&2
		exit 1
	fi
}

# Fetch manifest with retries
fetch_manifest() {
	local -r max=$MAX_RETRIES
	local attempt=1

	echo "Fetching manifest from template-repo..."

	while [[ $attempt -le $max ]]; do
		if curl -sSL -f "$MANIFEST_URL" -o "$MANIFEST_FILE" 2>/dev/null; then
			# Validate JSON structure
			if ! jq -e '.schema_version' "$MANIFEST_FILE" >/dev/null 2>&1; then
				echo -e "${RED}Error: Invalid manifest format${NORMAL}" >&2
				rm -f "$MANIFEST_FILE"
				exit 1
			fi
			return 0
		fi

		if [[ $attempt -lt $max ]]; then
			echo -e "${YELLOW}Fetch failed, retrying in ${RETRY_DELAY}s...${NORMAL}" >&2
			sleep "$RETRY_DELAY"
			((attempt++))
		else
			echo -e "${RED}Error: Failed to fetch manifest after $max attempts${NORMAL}" >&2
			exit 1
		fi
	done
}

# Download a file with verification
download_file() {
	local filepath="$1"
	local expected_checksum="${2:-}"
	local temp_file="${filepath}.tmp"
	local backup_file="${filepath}.pre-update-backup"
	local -r max=$MAX_RETRIES
	local attempt=1
	local err_file="${temp_file}.err"

	# Ensure the target directory exists (defense in depth: derived repos
	# may receive files under paths whose parent dirs don't exist yet)
	mkdir -p "$(dirname "$filepath")" || return 1

	# Backup existing file
	if [[ -f "$filepath" ]]; then
		cp "$filepath" "$backup_file"
	fi

	while [[ $attempt -le $max ]]; do
		if curl -sSL -f "$TEMPLATE_URL/$filepath" -o "$temp_file" 2>"$err_file"; then
			# Verify it's not empty
			if [[ ! -s "$temp_file" ]]; then
				echo -e "      ${RED}Downloaded file is empty${NORMAL}"
				rm -f "$temp_file" "$err_file"
				[[ -f "$backup_file" ]] && mv "$backup_file" "$filepath"
				return 1
			fi

			# Verify checksum if expected checksum provided
			if [[ -n "$expected_checksum" ]]; then
				local downloaded_checksum
				downloaded_checksum=$(compute_checksum "$temp_file")
				if [[ "$downloaded_checksum" != "$expected_checksum" ]]; then
					echo -e "      ${RED}Checksum mismatch${NORMAL}"
					echo -e "      expected: $expected_checksum"
					echo -e "      actual:   $downloaded_checksum"
					rm -f "$temp_file" "$err_file"
					[[ -f "$backup_file" ]] && mv "$backup_file" "$filepath"
					return 1
				fi
			fi

			# Move into place and clean up
			mv "$temp_file" "$filepath"
			rm -f "$backup_file" "$err_file"

			# Make executable, including sourced libraries like common.sh:
			# super-linter v9's BASH_EXEC fails any shebang'd shell file
			# without the +x bit, and a raw-content download carries no
			# git mode, so this chmod is the only way the bit reaches
			# derived repos (#449)
			chmod +x "$filepath"

			return 0
		fi

		if [[ $attempt -lt $max ]]; then
			sleep "$RETRY_DELAY"
			((attempt++))
		else
			echo -e "      ${RED}Download failed after $max attempts${NORMAL}"
			if [[ -s "$err_file" ]]; then
				echo -e "      ${RED}curl error: $(<"$err_file")${NORMAL}"
			fi
			rm -f "$temp_file" "$err_file"
			[[ -f "$backup_file" ]] && mv "$backup_file" "$filepath"
			return 1
		fi
	done
}

# Process a single file
process_file() {
	local filepath="$1"

	# Reject unsafe manifest paths before any filesystem use (#347)
	if ! validate_filepath "$filepath"; then
		local safe_filepath
		safe_filepath=$(sanitize_for_display "$filepath")
		# printf '%s' honors sanitize_for_display's contract: literal
		# backslash text in the key can't be re-interpreted into escapes
		printf '  %b' "${RED}✗${NORMAL} "
		printf '%s\n' "$safe_filepath - invalid path in manifest, skipping"
		((failed_count++)) || true
		return
	fi

	# Check if this is a cleaned file (or under a cleaned directory)
	local is_cleaned=false
	if jq -e --arg fp "$filepath" '.cleaned_files // [] | any(. as $p | ($fp | startswith($p + "/")) or ($fp == $p))' "$MANIFEST_FILE" >/dev/null 2>&1; then
		is_cleaned=true
	fi

	# Get versions array from manifest
	local versions_json
	versions_json=$(jq -r --arg fp "$filepath" '.files[$fp].versions // []' "$MANIFEST_FILE")

	if [[ "$versions_json" == "[]" ]]; then
		echo -e "  ${YELLOW}⚠${NORMAL} $filepath - not in manifest, skipping"
		return
	fi

	# Get latest version info
	local latest_checksum latest_version
	latest_checksum=$(echo "$versions_json" | jq -r '.[0].checksum')
	latest_version=$(echo "$versions_json" | jq -r '.[0].version')

	# Check if file exists locally
	if [[ ! -f "$filepath" ]]; then
		# If it's a cleaned file, skip it (intentionally removed)
		if [[ "$is_cleaned" == true ]]; then
			echo -e "  ${GREEN}⊘${NORMAL} $filepath - removed by clean_template, skipping"
			((skipped_cleaned_count++)) || true
			return
		fi
		echo -e "  ${BLUE}↓${NORMAL} $filepath - new file, downloading"
		if download_file "$filepath" "$latest_checksum"; then
			echo -e "      ${GREEN}Downloaded successfully${NORMAL}"
			((downloaded_new_count++)) || true
			new_files+="$filepath"$'\n'
			note_self_update "$filepath"
		else
			((failed_count++)) || true
		fi
		return
	fi

	# A cleaned file that is still on disk is debris clean_template should
	# have removed (pre-#465 forks still carry generate_checksums.sh).
	# Refreshing it would keep the debris alive and, for that script, turn
	# super-linter's EDITORCONFIG check red downstream (#509). Leave it
	# alone and point at reclean, the tool with the authority to remove it
	if [[ "$is_cleaned" == true ]]; then
		echo -e "  ${YELLOW}⚠${NORMAL} $filepath - removed by clean_template but still present; run 'just reclean'"
		((cleaned_present_count++)) || true
		return
	fi

	# Compute local checksum
	local local_checksum
	local_checksum=$(compute_checksum "$filepath")

	# Check if already at latest
	if [[ "$local_checksum" == "$latest_checksum" ]]; then
		# The +x bit is reconciled even when the content is current (#508):
		# chmod only happens in download_file, so a script that a pre-v11.5
		# updater delivered without the bit would otherwise stay 644 for
		# good, and super-linter's BASH_EXEC fails it
		if [[ "$filepath" == .just/lib/*.sh && ! -x "$filepath" ]]; then
			if chmod +x "$filepath"; then
				echo -e "  ${GREEN}✓${NORMAL} $filepath - already at latest, made executable"
				((mode_fixed_count++)) || true
			else
				echo -e "  ${RED}✗${NORMAL} $filepath - already at latest, but chmod +x failed"
				((failed_count++)) || true
			fi
			return
		fi
		echo -e "  ${GREEN}✓${NORMAL} $filepath - already at latest${NORMAL}"
		((skipped_current_count++)) || true
		return
	fi

	# Check if local checksum matches any known version
	local match_found=false
	local matched_version=""

	while read -r known_sum known_ver; do
		if [[ "$local_checksum" == "$known_sum" ]]; then
			match_found=true
			matched_version="$known_ver"
			break
		fi
	done < <(echo "$versions_json" | jq -r '.[] | "\(.checksum) \(.version)"')

	if [[ "$match_found" == false ]]; then
		echo -e "  ${YELLOW}⚠${NORMAL} $filepath - has local modifications, skipping"
		((skipped_modified_count++)) || true
		return
	fi

	# Update needed
	local version_info=""
	if [[ -n "$matched_version" && -n "$latest_version" ]]; then
		version_info=" ${matched_version} → ${latest_version}"
	fi

	echo -e "  ${BLUE}⬆${NORMAL} $filepath - updating${version_info}"
	if download_file "$filepath" "$latest_checksum"; then
		echo -e "      ${GREEN}Updated successfully${NORMAL}"
		((updated_count++)) || true
		note_version_range "$matched_version" "$latest_version"
		note_self_update "$filepath"
	else
		((failed_count++)) || true
	fi
}

# Print a sort key for a vX.Y version string, or nothing for a string of
# another shape (the caller then ignores it). 10# keeps a leading zero from
# reading as octal
version_key() {
	if [[ "$1" =~ ^v([0-9]+)\.([0-9]+)$ ]]; then
		printf '%06d%06d\n' "$((10#${BASH_REMATCH[1]}))" "$((10#${BASH_REMATCH[2]}))"
	fi
}

# Widen the version range the updated files moved through (#517): the
# lowest version any file was updated from, the highest any was updated to.
# [[ < ]] and [[ > ]] compare strings, not numbers. That is safe here only
# because version_key pads both parts to the same width, so v12.10 sorts
# after v12.9 (a bare "12.10" < "12.9" would not)
note_version_range() {
	local from_key to_key
	from_key=$(version_key "$1")
	to_key=$(version_key "$2")
	[[ -n "$from_key" && -n "$to_key" ]] || return 0
	if [[ -z "$from_version" || "$from_key" < "$(version_key "$from_version")" ]]; then
		from_version="$1"
	fi
	if [[ -z "$to_version" || "$to_key" > "$(version_key "$to_version")" ]]; then
		to_version="$2"
	fi
	return 0
}

# Record that this sync replaced the running script (#500). download_file
# renames the new file over the path, and bash keeps reading the old inode
# to the end of the run, so this run goes on with the logic it started
# with. main hands off to the new copy for one more pass (#515), so the new
# logic runs in the same sync instead of on the next one
note_self_update() {
	[[ "$1" == "$SELF_PATH" ]] && script_updated=true
	return 0
}

# The module path a skip-marker line names, from the text after `skip`
# ($1): the first whitespace-delimited word, with or without a matching
# pair of quotes around it. Sets skip_marker_path; a module counts as
# skipped only when this equals its path as a whole string. Only called for
# a line that matched IMPORT_SKIP_RE. Always returns 0
skip_marker_path=""
skip_marker_names() {
	local text="$1"
	text="${text%%[[:space:]]*}"
	case "$text" in
		"'"*"'" | '"'*'"')
			text="${text#?}"
			text="${text%?}"
			;;
	esac
	skip_marker_path="$text"
	return 0
}

# Find the justfile: JUSTFILE is the first of JUSTFILE_NAMES present, or
# empty when none is. Always returns 0
find_justfile() {
	local name
	JUSTFILE=""
	for name in "${JUSTFILE_NAMES[@]}"; do
		if [[ -f "$name" ]]; then
			JUSTFILE="$name"
			return 0
		fi
	done
	return 0
}

# Read justfile $1 once (#516) and record what every caller needs: the
# normalized .just/ paths it imports (justfile_imports), the module paths
# its skip markers name (justfile_skips), the line new import lines go
# after (import_anchor_line, 0 when there is no .just/ import) and that
# line's ending (justfile_eol). Always returns 0 (the callers test the
# globals - a non-zero status here would end the run under set -e).
#
# Every spelling just accepts for the same file counts as imported
# (checked against just 1.59.0): import or import?, single or double
# quotes, a space after the keyword or none, a trailing comment, and a
# leading ./ or /./ segments. The match is deliberately generous: a module
# read as "already imported" is never added a second time, and importing
# one module twice makes just refuse the whole justfile.
#
# What does not count: an indented line (just rejects an indented import,
# and an indented `import '...'` inside a recipe body is recipe text), a
# commented-out line, and a glob (just treats an import path as a literal
# file name, so '.just/*.just' imports nothing)
scan_justfile_imports() {
	local justfile="$1"
	local line n=0 rest path last_line=""
	justfile_imports=$'\n'
	justfile_skips=$'\n'
	import_anchor_line=0
	justfile_eol=""
	while IFS= read -r line || [[ -n "$line" ]]; do
		((n += 1))
		last_line="$line"
		if [[ "$line" =~ $IMPORT_SKIP_RE ]]; then
			skip_marker_names "${BASH_REMATCH[1]}"
			[[ -z "$skip_marker_path" ]] || justfile_skips+="$skip_marker_path"$'\n'
		fi
		[[ "$line" =~ $JUST_IMPORT_RE ]] || continue
		case "${BASH_REMATCH[1]}" in
			"'" | '"') ;;
			*) continue ;;
		esac
		# New import lines follow the last column-0 import of a .just/ path,
		# with the same line ending
		import_anchor_line=$n
		justfile_eol=""
		[[ "$line" != *$'\r' ]] || justfile_eol=$'\r'
		# The path is the text up to the closing quote, so a trailing
		# comment (and a CRLF line's \r) is left out
		rest="${BASH_REMATCH[3]}"
		path="${rest%%"${BASH_REMATCH[1]}"*}"
		# Drop a leading ./ and /./ segments. Prefix/suffix expansion
		# rather than ${path/\/.\//\/}: bash 3.2 keeps the backslash in a
		# replacement string
		while [[ "$path" == ./* ]]; do
			path="${path#./}"
		done
		while [[ "$path" == */./* ]]; do
			path="${path%%/./*}/${path#*/./}"
		done
		justfile_imports+="$path"$'\n'
	done < "$justfile"
	# No .just/ import to follow: new lines go at the end, and take the
	# last line's ending
	if [[ "$import_anchor_line" -eq 0 && "$last_line" == *$'\r' ]]; then
		justfile_eol=$'\r'
	fi
	return 0
}

# Add the import lines in $2 (newline-separated) to justfile $1: after its
# last column-0 import of a .just/ path, or at the end of a justfile that
# has none. Every line is rewritten with a line terminator, so a justfile
# that lacked its final newline gets one and a new line cannot be glued
# onto the last recipe. A CRLF justfile gets CRLF new lines (#516). The
# lines come from check_justfile_imports alone and name only plain module
# names (MODULE_NAME_RE), so nothing from the manifest can carry a quote or
# a newline into the justfile. Uses the globals scan_justfile_imports set
# for this justfile.
#
# The new text is written through the justfile's inode (cat >), the way
# reclean's import strip does it, so the file keeps its mode. A failed write
# leaves the new text in justfile.tmp and returns 1
add_justfile_imports() {
	local justfile="$1"
	local new_lines="$2"
	local -a lines=() add=() out=()
	local line i

	while IFS= read -r line; do
		[[ -n "$line" ]] || continue
		add+=("${line}${justfile_eol}")
	done <<< "$new_lines"
	# Nothing to add: the justfile is left untouched. This also keeps the
	# empty-array expansions below off bash 3.2, where "${add[@]}" of an
	# empty array is an unbound-variable error under set -u (#516)
	[[ ${#add[@]} -gt 0 ]] || return 0
	while IFS= read -r line || [[ -n "$line" ]]; do
		lines+=("$line")
	done < "$justfile"

	for ((i = 0; i < ${#lines[@]}; i++)); do
		out+=("${lines[$i]}")
		if [[ $((i + 1)) -eq $import_anchor_line ]]; then
			out+=("${add[@]}")
		fi
	done
	# No .just/ import to follow (anchor 0): the lines go at the end
	[[ "$import_anchor_line" -gt 0 ]] || out+=("${add[@]}")

	if ! printf '%s\n' ${out[@]+"${out[@]}"} > "${justfile}.tmp"; then
		echo -e "      ${RED}could not write ${justfile}.tmp${NORMAL}"
		return 1
	fi
	if ! cat "${justfile}.tmp" > "$justfile"; then
		echo -e "      ${RED}could not write $justfile - the new text is in ${justfile}.tmp${NORMAL}"
		return 1
	fi
	rm -f "${justfile}.tmp"
	return 0
}

# A module is only reachable once the root justfile imports it, and the
# justfile is each repo's own file: nothing in the sync looked at it, so a
# module that arrived in a repo that already existed landed on disk with no
# import line, where just never reads it (#500: hooks.just reached nearly
# every derived repo that already existed when it arrived, and `just --list`
# showed no hooks_install there until the line was added by hand).
#
# This pass lists every manifest-tracked module that is on disk and not in
# cleaned_files (the template-only pair never gets an import line; reclean's
# Audit 2 strips such a line), and asks once about the ones justfile does
# not import. It keys on the state of the repo, not on what this run
# downloaded, so a repo that missed a line in an earlier sync is asked too.
#
# A prompt, not a silent edit: the justfile is the repo's own file, and this
# is the one-narrow-edit-one-y/N shape reclean uses. Anything but a y -
# including the end of stdin, which is what a scripted run gets - leaves
# the justfile alone, prints the lines to add by hand, and makes the sync
# exit 1 (reclean's rule for a declined fix), so a scripted run reports the
# missing lines instead of passing silently. A skip marker in the justfile
# (IMPORT_SKIP_RE) says a module is left out on purpose and takes it out of
# this pass entirely
check_justfile_imports() {
	local filepath name safe_filepath line
	local new_lines="" new_count=0 present=0
	local skip_lines=""
	local response=""

	find_justfile
	# One read of the justfile serves every module below (#516)
	[[ -z "$JUSTFILE" ]] || scan_justfile_imports "$JUSTFILE"

	while IFS= read -r -d '' filepath; do
		# process_file already reported a key that is not a safe path
		validate_filepath "$filepath" || continue
		# A module this sync failed to deliver is not on disk yet
		[[ -f "$filepath" ]] || continue
		((present += 1))
		[[ -f "$JUSTFILE" ]] || continue
		[[ "$justfile_imports" != *$'\n'"$filepath"$'\n'* ]] || continue
		[[ "$justfile_skips" != *$'\n'"$filepath"$'\n'* ]] || continue
		name="${filepath#.just/}"
		name="${name%.just}"
		if [[ ! "$name" =~ $MODULE_NAME_RE ]]; then
			safe_filepath=$(sanitize_for_display "$filepath")
			printf '  %b' "${RED}✗${NORMAL} "
			printf '%s\n' "$safe_filepath - module name is not plain text, never written to $JUSTFILE"
			((failed_count++)) || true
			continue
		fi
		echo -e "  ${YELLOW}⚠${NORMAL} $filepath - on disk but $JUSTFILE does not import it"
		new_lines+="import? '$filepath'"$'\n'
		skip_lines+="# update_from_template: skip $filepath"$'\n'
		((new_count += 1))
	done < <(jq -j --arg module_re "$MODULE_PATH_RE" '
		. as $m
		| $m.files | keys[]
		| . as $k
		# The same shape as MODULE_PATH_RE, and the same cleaned_files
		# test process_file uses
		| select($k | test($module_re))
		| select((($m.cleaned_files // []) | map(. as $p | (($k | startswith($p + "/")) or ($k == $p)))) | any | not)
		| $k + "\u0000"' "$MANIFEST_FILE")

	if [[ "$present" -eq 0 ]]; then
		return 0
	fi
	if [[ -z "$JUSTFILE" ]]; then
		echo -e "  ${BLUE}⊘${NORMAL} no justfile in this directory - import lines were not checked (looks for: ${JUSTFILE_NAMES[*]})"
		return 0
	fi
	[[ "$new_count" -gt 0 ]] || return 0

	echo
	echo -e "${YELLOW}$new_count module(s) on disk that $JUSTFILE does not import - just cannot see their recipes${NORMAL}"
	echo "Add these line(s) to $JUSTFILE? (y/N)"
	while IFS= read -r line; do
		[[ -n "$line" ]] || continue
		printf '    %s\n' "$line"
	done <<< "$new_lines"
	# End of stdin counts as no, the same as reclean's prompts
	if ! read -r response; then
		response=""
	fi
	if [[ "$response" =~ ^[Yy]$ ]]; then
		if add_justfile_imports "$JUSTFILE" "$new_lines"; then
			echo -e "  ${GREEN}✓${NORMAL} added $new_count import line(s) to $JUSTFILE"
			imports_added_count=$new_count
		else
			echo -e "  ${RED}✗${NORMAL} could not add import lines to $JUSTFILE"
			((failed_count++)) || true
		fi
	else
		echo -e "  ${BLUE}⊘${NORMAL} $JUSTFILE left as-is - add the line(s) above by hand"
		echo "    to leave a module unimported on purpose, add a line like this to $JUSTFILE instead:"
		while IFS= read -r line; do
			[[ -n "$line" ]] || continue
			printf '    %s\n' "$line"
		done <<< "$skip_lines"
		imports_missing_count=$new_count
	fi
}

# Report what this sync changed in words, not only which files (#517):
# derived repos have no RELEASE_NOTES.md of their own (clean_template
# removes it), so a sync PR body or a CLAUDE.md module list has nothing to
# work from otherwise. Prints the template's release-note headings for the
# versions the updated files moved through (from_version exclusive,
# to_version inclusive) and the files that arrived new. Every failure here
# is a note, never an error: the sync itself already succeeded
print_whats_new() {
	local line ver title key from_key to_key shown=0
	[[ -n "$from_version" || -n "$new_files" ]] || return 0

	echo
	echo "What's new:"
	if [[ -n "$from_version" && -n "$to_version" ]]; then
		from_key=$(version_key "$from_version")
		to_key=$(version_key "$to_version")
		echo "  template release notes from $from_version to $to_version:"
		if RELEASE_NOTES_FILE=$(mktemp) \
			&& curl -sSL -f --max-time 20 "$RELEASE_NOTES_URL" -o "$RELEASE_NOTES_FILE" 2>/dev/null; then
			while IFS= read -r line || [[ -n "$line" ]]; do
				[[ "$line" =~ ^###[[:space:]]+(v[0-9]+\.[0-9]+)[[:space:]]+-[[:space:]]+(.*)$ ]] || continue
				ver="${BASH_REMATCH[1]}"
				title="${BASH_REMATCH[2]}"
				key=$(version_key "$ver")
				[[ "$key" > "$from_key" && ! "$key" > "$to_key" ]] || continue
				# Network text: no control bytes, printed with %s
				printf '    %s - %s\n' "$ver" "$(sanitize_for_display "$title")"
				((shown += 1))
			done < "$RELEASE_NOTES_FILE"
			[[ "$shown" -gt 0 ]] || echo "    (no release-note entries found for that range)"
		else
			echo "    (could not fetch the release notes)"
		fi
		echo "    $RELEASE_NOTES_WEB"
	fi
	if [[ -n "$new_files" ]]; then
		echo "  new files:"
		while IFS= read -r line; do
			[[ -n "$line" ]] || continue
			if [[ "$line" =~ $MODULE_PATH_RE ]]; then
				printf '    %s (new module - add it to any module list in your docs, such as CLAUDE.md)\n' "$line"
			else
				printf '    %s\n' "$line"
			fi
		done <<< "$new_files"
	fi
	return 0
}

# Cleanup
cleanup() {
	rm -f "$MANIFEST_FILE"
	[[ -z "$RELEASE_NOTES_FILE" ]] || rm -f "$RELEASE_NOTES_FILE"
	# Clean up any orphaned backup files older than 7 days
	find .just -name '*.pre-update-backup' -mtime +7 -delete 2>/dev/null || true
}

trap cleanup EXIT

# Main execution
main() {
	local handoff=false

	echo -e "${BLUE}Checking for template updates...${NORMAL}"
	echo

	check_dependencies
	fetch_manifest

	echo
	echo "Processing .just/*.just and .just/lib/*.sh, .just/lib/*.awk files:"

	# Get list of files from manifest (NUL-delimited so keys with
	# embedded newlines stay intact for validate_filepath to reject)
	while IFS= read -r -d '' filepath; do
		process_file "$filepath"
	done < <(jq -j '.files | keys[] | . + "\u0000"' "$MANIFEST_FILE")

	# This sync replaced the running script (#515): hand off to the new copy
	# for one more pass, unless the files did not all arrive or this run is
	# already the pass handed off to (the loop guard)
	if [[ "$script_updated" == true && "$failed_count" -eq 0 && -z "${!HANDOFF_ENV:-}" ]]; then
		handoff=true
	fi

	# A module this sync delivers is unreachable until justfile imports it.
	# On a handoff the new copy does this check instead, so an answer piped
	# into the recipe is still unread when the new copy prompts for it
	[[ "$handoff" == true ]] || check_justfile_imports

	# Print summary
	echo
	echo "Summary:"
	[[ $updated_count -gt 0 ]] && echo -e "  ${GREEN}Updated: $updated_count file(s)${NORMAL}"
	[[ $downloaded_new_count -gt 0 ]] && echo -e "  ${BLUE}Downloaded (new): $downloaded_new_count file(s)${NORMAL}"
	[[ $mode_fixed_count -gt 0 ]] && echo -e "  ${GREEN}Made executable: $mode_fixed_count file(s)${NORMAL}"
	[[ $skipped_modified_count -gt 0 ]] && echo -e "  ${YELLOW}Skipped (modified): $skipped_modified_count file(s)${NORMAL}"
	[[ $skipped_cleaned_count -gt 0 ]] && echo -e "  ${BLUE}Skipped (cleaned): $skipped_cleaned_count file(s)${NORMAL}"
	[[ $cleaned_present_count -gt 0 ]] && echo -e "  ${YELLOW}Cleaned but still present: $cleaned_present_count file(s) - run 'just reclean'${NORMAL}"
	[[ $skipped_current_count -gt 0 ]] && echo "  Already current: $skipped_current_count file(s)"
	[[ $failed_count -gt 0 ]] && echo -e "  ${RED}Failed: $failed_count file(s)${NORMAL}"
	[[ $imports_added_count -gt 0 ]] && echo -e "  ${GREEN}Import lines added to $JUSTFILE: $imports_added_count${NORMAL}"
	[[ $imports_missing_count -gt 0 ]] && echo -e "  ${YELLOW}Import lines still missing: $imports_missing_count (add them by hand - see above)${NORMAL}"

	print_whats_new

	if [[ "$handoff" == true ]]; then
		echo
		echo -e "${BLUE}→${NORMAL} $SELF_PATH changed during this sync - running the new copy"
		echo
		# A child, not exec, so this run's EXIT trap still removes its temp
		# files. The new copy's exit status is the sync's
		local rc=0
		env "$HANDOFF_ENV=1" "$BASH" "$SELF_PATH" "$@" || rc=$?
		exit "$rc"
	fi
	# No handoff although the script changed: a failed file, or this is
	# already the handed-off pass
	if [[ "$script_updated" == true ]]; then
		echo
		echo -e "  ${BLUE}note:${NORMAL} $SELF_PATH changed during this sync - this run used the copy of the script it started with"
		echo "    Run 'just update_from_template' again to run the new copy"
	fi

	echo
	if [[ $failed_count -gt 0 ]]; then
		echo -e "${RED}Template sync completed with errors${NORMAL}"
		exit 1
	fi
	# Import lines the justfile is still missing are a declined fix, and
	# reclean's rule applies: exit 1 until they are added, or the module is
	# marked as left out on purpose
	if [[ $imports_missing_count -gt 0 ]]; then
		echo -e "${YELLOW}Template sync finished, but $JUSTFILE is still missing $imports_missing_count import line(s)${NORMAL}"
		echo "Add the line(s) listed above, or run 'just update_from_template' again and answer y"
		echo "A module left unimported on purpose needs a '# update_from_template: skip' line in $JUSTFILE"
		exit 1
	fi
	echo -e "${GREEN}Template sync complete${NORMAL}"
}

main "$@"
