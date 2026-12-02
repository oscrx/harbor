#!/usr/bin/env bash
# Ports the patches of a build branch onto another Harbor release and pushes the
# result, so .github/workflows/build-patched-core.yml builds and publishes
# ghcr.io/<owner>/harbor-core:<new branch>.
#
# A build branch is named <release tag>-<name>, e.g. v2.16.0-proxycache-retry.
# Every commit on it after the release tag is carried over, this tooling included.
# The work happens in a separate git worktree; your own checkout is not touched.
#
# Usage:
#   release.sh [--no-push] <target tag> [source branch]   source: current branch
#   release.sh --continue <worktree>                       after fixing conflicts
#
# Environment: REMOTE (default origin), UPSTREAM_URL (default goharbor/harbor).
set -euo pipefail

REMOTE=${REMOTE:-origin}
UPSTREAM_URL=${UPSTREAM_URL:-https://github.com/goharbor/harbor.git}

die() { echo "release.sh: $*" >&2; exit 1; }

usage() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit "${1:-0}"; }

# publish <worktree>: push the branch checked out in the worktree, then remove it.
publish() {
	local wt=$1 branch owner
	branch=$(git -C "$wt" symbolic-ref --short HEAD)
	git -C "$wt" push -u "$REMOTE" "$branch"
	git worktree remove "$wt" 2>/dev/null ||
		echo "Kept $wt because it has local changes; remove it with: git worktree remove --force $wt"
	owner=$(git remote get-url "$REMOTE" | sed -E 's#.*github\.com[:/]([^/]+)/.*#\1#' | tr '[:upper:]' '[:lower:]')
	echo
	echo "Pushed $branch. Building ghcr.io/$owner/harbor-core:$branch"
	echo "Follow it with: gh run list --branch $branch"
}

case ${1:-} in
	-h | --help | '') usage ;;
	--continue)
		wt=${2:-}
		[[ -n $wt && -d $wt ]] || die "--continue needs the worktree path"
		[[ -z $(git -C "$wt" diff --name-only --diff-filter=U) ]] ||
			die "unresolved conflicts left in $wt: $(git -C "$wt" diff --name-only --diff-filter=U | tr '\n' ' ')"
		if (cd "$wt" && [[ -d $(git rev-parse --git-path sequencer) ]]); then
			GIT_EDITOR=true git -C "$wt" cherry-pick --continue ||
				die "cherry-pick stopped again; fix $wt and rerun --continue"
		fi
		publish "$wt"
		exit 0
		;;
esac

no_push=0
if [[ $1 == --no-push ]]; then
	no_push=1
	shift
fi
[[ $# -ge 1 ]] || usage 1

target=$1
source=${2:-$(git symbolic-ref --short HEAD)}

[[ $target =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "target '$target' is not a release tag like v2.15.5"
[[ $source =~ ^(v[0-9]+\.[0-9]+\.[0-9]+)-(.+)$ ]] || die "source '$source' is not named <release tag>-<name>"
base=${BASH_REMATCH[1]}
branch=$target-${BASH_REMATCH[2]}

for tag in "$base" "$target"; do
	git rev-parse -q --verify "refs/tags/$tag" >/dev/null ||
		git fetch -q --no-tags "$UPSTREAM_URL" "refs/tags/$tag:refs/tags/$tag" ||
		die "tag $tag not found locally or at $UPSTREAM_URL"
done
git merge-base --is-ancestor "$base" "$source" || die "$source is not based on $base"
! git rev-parse -q --verify "refs/heads/$branch" >/dev/null || die "branch $branch already exists locally"
[[ -z $(git ls-remote --heads "$REMOTE" "$branch") ]] || die "branch $branch already exists on $REMOTE"

commits=$(git rev-list --reverse --no-merges "$base..$source")
[[ -n $commits ]] || die "no commits on $source after $base"

wt=${TMPDIR:-/tmp}
wt="${wt%/}/harbor-$branch"
[[ ! -e $wt ]] || die "$wt already exists"

echo "Porting $(wc -l <<<"$commits" | tr -d ' ') commit(s) from $source onto $target as $branch"
git worktree add -q -b "$branch" "$wt" "refs/tags/$target^{commit}"
# shellcheck disable=SC2086 # one argument per commit
if ! git -C "$wt" cherry-pick $commits; then
	cat >&2 <<EOF

Cherry-pick stopped on a conflict in $wt.
Resolve it there ('git -C $wt status'), 'git add' the files, then run:
  $0 --continue $wt
EOF
	exit 2
fi

if ((no_push)); then
	echo "Not pushed. Check $wt, then run: $0 --continue $wt"
	exit 0
fi
publish "$wt"
