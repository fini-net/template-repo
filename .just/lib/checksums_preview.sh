#!/usr/bin/env bash
# Print the CHECKSUMS.json that main will have once this branch is squash-merged
#
# Usage: checksums_preview.sh [--check] <base-ref> <title>
#
# Squash-merges HEAD onto <base-ref> in a throwaway worktree, commits the
# result with <title> as its subject (the PR title, which is what a squash
# merge uses), and runs that tree's generate_checksums.sh there. The
# manifest goes to stdout; diagnostics go to stderr.
#
# Why a preview instead of generating on the branch (#202): the generator
# labels each entry from the subject of the commit that produced it. On a
# branch those are the branch's own commits, review fixes included, and a
# fix commit without the vX.Y token mints a blank-version entry that the
# squash later erases. Generating against the simulated squash gives the
# manifest main will actually hold, so the only subject that matters is the
# title. GitHub appends " (#N)" to the squash subject; that suffix carries
# no vX.Y token, so leaving it off here changes nothing.
#
# --check also compares the generated manifest with the .just/CHECKSUMS.json
# in the squashed tree, which is the copy main will hold after the merge. On
# a branch behind main that is main's copy merged with the branch's, not the
# branch's own. Exit codes: 0 match, 3 mismatch (a diff goes to stderr), 1
# or 2 for any other failure. The manifest still goes to stdout either way,
# so a caller can write it on a mismatch without a second run.
#
# Only committed history is seen. Uncommitted edits are not part of what
# gets pushed, so they are not part of the preview either.
#
# Template-repo only: clean_template removes this script along with
# generate_checksums.sh.
set -euo pipefail

check=false
if [[ "${1:-}" == "--check" ]]; then
	check=true
	shift
fi
if [[ $# -ne 2 || -z "$1" || -z "$2" ]]; then
	echo "Usage: $0 [--check] <base-ref> <title>" >&2
	exit 2
fi
base_ref="$1"
title="$2"

for cmd in git jq; do
	if ! command -v "$cmd" &>/dev/null; then
		echo "Error: $cmd is required but not installed" >&2
		exit 1
	fi
done

repo_root=$(git rev-parse --show-toplevel)
head_sha=$(git -C "$repo_root" rev-parse --verify HEAD)
if ! base_sha=$(git -C "$repo_root" rev-parse --verify --quiet "$base_ref^{commit}"); then
	echo "Error: base ref '$base_ref' does not name a commit (fetch it first?)" >&2
	exit 1
fi

if [[ -n "$(git -C "$repo_root" status --porcelain -- .just ':(exclude).just/CHECKSUMS.json')" ]]; then
	echo "Note: uncommitted changes under .just/ are not part of the preview (it reads commits only)" >&2
fi

scratch=$(mktemp -d)
worktree="$scratch/squash"
cleanup() {
	git -C "$repo_root" worktree remove --force "$worktree" >/dev/null 2>&1 || true
	rm -rf "$scratch"
	git -C "$repo_root" worktree prune >/dev/null 2>&1 || true
}
trap cleanup EXIT

git -C "$repo_root" worktree add --quiet --detach "$worktree" "$base_sha" >&2

if ! git -C "$worktree" merge --squash --quiet "$head_sha" >/dev/null 2>"$scratch/merge.err"; then
	echo "Error: this branch does not squash cleanly onto $base_ref - rebase on it first" >&2
	sed 's/^/  /' "$scratch/merge.err" >&2
	exit 1
fi

# The commit is local to the throwaway worktree. Hooks are skipped (the
# repo's pre-commit hook would lint the scratch tree), signing is off, and
# a fixed identity keeps CI runners without git config working. None of
# these reach the manifest: it records checksums and subjects only.
git -C "$worktree" \
	-c user.name=checksums-preview -c user.email=checksums-preview@localhost \
	-c commit.gpgsign=false \
	commit --quiet --no-verify --allow-empty -m "$title" >&2

if [[ ! -f "$worktree/.just/lib/generate_checksums.sh" ]]; then
	echo "Error: the squashed tree has no .just/lib/generate_checksums.sh" >&2
	exit 1
fi

(cd "$worktree" && bash .just/lib/generate_checksums.sh) >"$scratch/generated.json"
cat "$scratch/generated.json"

if [[ "$check" == true ]]; then
	committed="$worktree/.just/CHECKSUMS.json"
	if [[ ! -f "$committed" ]]; then
		echo "Mismatch: the squashed tree has no .just/CHECKSUMS.json" >&2
		exit 3
	fi
	if ! cmp -s "$committed" "$scratch/generated.json"; then
		echo "Mismatch: .just/CHECKSUMS.json after the squash is not what main will regenerate" >&2
		echo "  (diff: committed -> regenerated, first 60 lines)" >&2
		diff -u "$committed" "$scratch/generated.json" | sed -n '3,62p' >&2 || true
		exit 3
	fi
fi
