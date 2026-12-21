# shellcheck shell=bash
# push: the way a branch reaches GitHub. It runs the check when this
# tree has no passed one, pushes the branch, and posts the commit status
# "local / flake-check" that the ruleset requires for a merge. GitHub
# Actions checks nothing (documentation/docs/ci.md).
#
# Also the way to give someone else's branch its status (a Dependabot
# PR): `gh pr checkout <n>` in a worktree, then `push`.
set -euo pipefail

context="local / flake-check"

case "${1:-}" in
  -h | --help)
    cat <<'USAGE'
usage: push [git push arguments]
  check (skipped when this tree already passed), git push, then the
  commit status "local / flake-check" on HEAD.
USAGE
    exit 0
    ;;
esac

branch=$(git branch --show-current)
if [ -z "$branch" ] || [ "$branch" = main ]; then
  echo "push: on '${branch:-a detached HEAD}'. Work on a branch in its own worktree (worktree new <branch>)." >&2
  exit 1
fi

check --if-needed

if git rev-parse -q --verify '@{upstream}' >/dev/null 2>&1; then
  git push "$@"
else
  git push --set-upstream origin HEAD "$@"
fi

sha=$(git rev-parse HEAD)
gh api --silent -X POST "repos/{owner}/{repo}/statuses/$sha" \
  -f state=success \
  -f context="$context" \
  -f description="nix flake check passed locally"
echo "push: $context = success on $sha"
