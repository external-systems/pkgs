# shellcheck shell=bash
# check-consumers [--eval-only] [repo...]: this working tree as the org-pkgs
# of the org repos cloned next to it, before a PR here merges. A change
# to a flake module, the shell or nixpkgs can break every repo, and a
# repo only finds out at its next `nix flake update org-pkgs`.
#
# Per repo (default: every sibling clone whose flake.lock has an
# org-pkgs input):
#   1. `nix flake check --override-input org-pkgs path:<here>`: the
#      repo's whole check. --eval-only skips the builds (fast, but a
#      repo whose checks import from a derivation, like skills, then
#      fails with "path is not valid").
#   2. With infra/<stack>/: the generated OpenTofu config of each stack,
#      the repo's lock against this tree. "unchanged", or the diff: what
#      the PR body must say the change does to that repo's stacks.
# First each clone is fast-forwarded to origin/main (`worktree sync`): a
# stale clone fails, or passes, for reasons its repo no longer has. One
# that cannot be is checked as it is, with a warning. Nothing else is
# written to a consumer: the override is for these commands only. Exit 1 when a repo's check fails.
set -euo pipefail

build=""
repos=()
for arg in "$@"; do
  case "$arg" in
    --eval-only) build=--no-build ;;
    -h | --help)
      echo "usage: check-consumers [--eval-only] [repo...]"
      exit 0
      ;;
    *) repos+=("$arg") ;;
  esac
done

here=$(git rev-parse --show-toplevel)
common=$(git rev-parse --path-format=absolute --git-common-dir)
clones=$(dirname "$(dirname "$common")")
system=$(nix eval --raw --impure --expr builtins.currentSystem)
log=$(mktemp)
trap 'rm -f "$log"' EXIT

# Private inputs (external-systems/secrets) need a token for this run.
if token=$(gh auth token 2>/dev/null); then
  export NIX_CONFIG="${NIX_CONFIG:-}
access-tokens = github.com=$token"
fi

if [ ${#repos[@]} -eq 0 ]; then
  for lock in "$clones"/*/flake.lock; do
    dir=$(dirname "$lock")
    [ "$dir" != "$(dirname "$common")" ] || continue
    if jq -e '.nodes.root.inputs["org-pkgs"]' "$lock" >/dev/null 2>&1; then
      repos+=("$(basename "$dir")")
    fi
  done
fi

worktree sync "${repos[@]}" ||
  echo "check-consumers: WARNING: a clone above is not at origin/main; its result may be about old code" >&2

config_of() {
  nix build --no-link --print-out-paths "$@" 2>/dev/null | tail -n 1
}

failed=()
for repo in "${repos[@]}"; do
  dir="$clones/$repo"
  if [ ! -f "$dir/flake.nix" ]; then
    echo "== $repo: no clone at $dir" >&2
    failed+=("$repo")
    continue
  fi
  # shellcheck disable=SC2086
  if nix flake check $build --override-input org-pkgs "path:$here" "$dir" >"$log" 2>&1; then
    echo "== $repo: check ok"
  else
    echo "== $repo: check FAILED"
    grep -E "error:|^❌" -A 6 "$log" | head -n 30 | sed 's/^/   /'
    failed+=("$repo")
    continue
  fi
  for stack in "$dir"/infra/*/default.nix; do
    [ -e "$stack" ] || continue
    name=$(basename "$(dirname "$stack")")
    attr="legacyPackages.$system.infra.$name.configuration"
    old=$(config_of "$dir#$attr")
    new=$(config_of --override-input org-pkgs "path:$here" "$dir#$attr")
    if [ -z "$old" ] || [ -z "$new" ]; then
      echo "   stack $name: cannot build its config"
      failed+=("$repo")
    elif [ "$old" = "$new" ]; then
      echo "   stack $name: config unchanged"
    else
      echo "   stack $name: config changes"
      diff <(jq -S . "$old") <(jq -S . "$new") | grep '^[<>]' | head -n 40 | sed 's/^/     /' || true
    fi
  done
done

if [ ${#failed[@]} -gt 0 ]; then
  echo "check-consumers: failed for ${failed[*]}" >&2
  exit 1
fi
echo "check-consumers: ${#repos[@]} repos ok"
