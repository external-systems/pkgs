# shellcheck shell=bash
# check: every flake check and the repo's org.check.extraCommands (those
# are appended to this file by devenv.nix). The local gate of the org:
# the pre-push hook runs `check --if-needed`, and GitHub Actions never
# runs it (documentation/docs/ci.md).
#
# A pass is remembered by git tree id in <clone>/.git/org-check/, shared
# by all worktrees, so a tree is checked once: `check`, commit, `push`
# runs the check a single time. Only a plain `check` (no arguments) of a
# working directory that equals its index is remembered.
set -euo pipefail

stamps=$(git rev-parse --path-format=absolute --git-common-dir)/org-check

# The tree id of the working directory, or nothing when it has unstaged
# changes or untracked files (then no tree id describes what was checked).
worktree_tree() {
  if git diff --quiet && [ -z "$(git ls-files --others --exclude-standard)" ]; then
    git write-tree 2>/dev/null || true
  fi
}

tree=$(worktree_tree)
if [ "${1:-}" = --if-needed ]; then
  shift
  head=$(git rev-parse 'HEAD^{tree}')
  if [ -e "$stamps/$head" ]; then
    echo "check: tree $head already passed"
    exit 0
  fi
  if [ "$tree" != "$head" ]; then
    echo "check: the working directory differs from HEAD, and HEAD's tree has no passed check." >&2
    echo "check: commit or stash the changes, then push again." >&2
    exit 1
  fi
fi

remember=false
if [ -n "$tree" ] && [ $# -eq 0 ]; then remember=true; fi
on_exit() {
  status=$?
  if [ "$status" -eq 0 ] && $remember && [ "$(worktree_tree)" = "$tree" ]; then
    mkdir -p "$stamps"
    touch "$stamps/$tree"
    # Old passes are of no use: keep the directory small.
    find "$stamps" -type f -mtime +30 -delete
  fi
}
trap on_exit EXIT

# The repo's flake-check app (org-pkgs flakeModules.default) fails on
# dangerous evaluation warnings; plain nix flake check where a repo does
# not have it yet.
if nix eval --raw ".#apps.$(nix eval --raw --impure --expr builtins.currentSystem).flake-check.program" >/dev/null 2>&1; then
  nix run .#flake-check -- "$@"
else
  nix flake check "$@"
fi
