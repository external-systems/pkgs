# shellcheck shell=bash
# worktree: one git worktree per PR branch, so several sessions (people
# or agents) can work in one repo at once while the clone stays on main.
# Worktrees live in <clones dir>/.worktrees/<repo>/<branch>, next to the
# clones (~/external-systems/.worktrees/... for the org), outside every
# repo tree. Sourced by the org devenv shell's `worktree` script.
set -euo pipefail

usage() {
  cat <<'USAGE'
usage: worktree sync [repo...]  fast-forward every clone next to this one (or the named ones) to origin/main
       worktree new <branch>   create <branch> from origin/main in its own worktree; print the path
       worktree list           list this repo's worktrees and their PR state
       worktree prune          remove worktrees whose PR merged or closed, then update main
USAGE
}

# The main clone, also when called from inside a worktree.
common=$(git rev-parse --path-format=absolute --git-common-dir)
clone=$(dirname "$common")
repo=$(basename "$clone")
root="${WORKTREE_ROOT:-$(dirname "$clone")/.worktrees}/$repo"

pr_state() {
  (cd "$clone" && gh pr view "$1" --json state --jq .state 2>/dev/null) || echo NONE
}

# Branch and path of every worktree except the main clone.
worktrees() {
  git -C "$clone" worktree list --porcelain | awk -v clone="$clone" '
    /^worktree / { path = substr($0, 10) }
    /^branch /   { branch = substr($0, 19); if (path != clone) print branch "\t" path }
  '
}

update_main() {
  if [ "$(git -C "$clone" branch --show-current)" = main ] && [ -z "$(git -C "$clone" status --porcelain)" ]; then
    git -C "$clone" pull --ff-only --quiet && echo "main: $(git -C "$clone" log --oneline -1)"
  else
    echo "main clone is not a clean checkout of main; left as is: $clone" >&2
  fi
}

# Fetch one clone and fast-forward its main. A clone on another branch or
# with changes is only reported. Fails when the clone is not at origin/main.
sync_clone() {
  local dir=$1 name branch before after
  name=$(basename "$dir")
  if ! git -C "$dir" fetch --quiet origin 2>/dev/null; then
    echo "$name: FETCH FAILED, may be stale"
    return 1
  fi
  branch=$(git -C "$dir" branch --show-current)
  if [ "$branch" != main ]; then
    echo "$name: SKIPPED, on '${branch:-a detached HEAD}', not main"
    return 1
  fi
  if [ -n "$(git -C "$dir" status --porcelain)" ]; then
    echo "$name: SKIPPED, has uncommitted changes"
    return 1
  fi
  before=$(git -C "$dir" rev-parse HEAD)
  if ! git -C "$dir" merge --quiet --ff-only origin/main >/dev/null 2>&1; then
    echo "$name: SKIPPED, main has diverged from origin/main"
    return 1
  fi
  after=$(git -C "$dir" rev-parse HEAD)
  if [ "$before" = "$after" ]; then
    echo "$name: current"
  else
    echo "$name: updated, $(git -C "$dir" rev-list --count "$before..$after") commits"
  fi
}

case "${1:-}" in
  sync)
    shift
    clones=$(dirname "$clone")
    dirs=()
    if [ $# -gt 0 ]; then
      for name in "$@"; do
        if [ ! -d "$clones/$name/.git" ]; then
          echo "worktree: no clone at $clones/$name" >&2
          exit 1
        fi
        dirs+=("$clones/$name")
      done
    else
      # A worktree's .git is a file: only clones have the directory.
      for git_dir in "$clones"/*/.git; do
        if [ -d "$git_dir" ]; then dirs+=("$(dirname "$git_dir")"); fi
      done
    fi
    pids=()
    for dir in "${dirs[@]}"; do
      sync_clone "$dir" &
      pids+=($!)
    done
    stale=0
    for pid in "${pids[@]}"; do wait "$pid" || stale=1; done
    exit "$stale"
    ;;
  new)
    branch=${2:?$(usage)}
    path="$root/$branch"
    git -C "$clone" fetch --quiet origin
    git -C "$clone" worktree add --quiet "$path" -b "$branch" origin/main
    # Git hooks live in the clone and all worktrees share them, but each
    # worktree reads its own .pre-commit-config.yaml, which the devenv
    # shell writes. Enter it once so the first commit finds the config.
    if [ -f "$path/devenv.yaml" ]; then
      (cd "$path" && devenv shell -- true >/dev/null 2>&1) ||
        echo "worktree: devenv shell failed in $path; enter it before committing" >&2
    fi
    echo "$path"
    ;;
  list)
    worktrees | while IFS=$'\t' read -r branch path; do
      printf '%-40s %-8s %s\n' "$branch" "$(pr_state "$branch")" "$path"
    done
    ;;
  prune)
    git -C "$clone" fetch --quiet --prune origin
    worktrees | while IFS=$'\t' read -r branch path; do
      state=$(pr_state "$branch")
      case "$state" in
        MERGED | CLOSED)
          if git -C "$clone" worktree remove "$path"; then
            git -C "$clone" branch -D "$branch" >/dev/null
            echo "removed $branch ($state)"
          else
            echo "kept $branch: its worktree has uncommitted changes ($path)" >&2
          fi
          ;;
        *) echo "kept $branch ($state)" ;;
      esac
    done
    git -C "$clone" worktree prune
    update_main
    ;;
  *)
    usage
    exit 2
    ;;
esac
