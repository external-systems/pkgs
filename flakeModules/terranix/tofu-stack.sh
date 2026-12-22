# shellcheck shell=bash
# tofu-<stack>: the one entry to a stack. Gates run here, before any
# 1Password read; each verb then makes exactly one `varlock run` (one
# approval) of the runner (tofu-run.sh).
#
#   tofu-<stack> --plan [args]     init, plan saved to .tofu/<stack>/tfplan, summary
#   tofu-<stack> --destroy [args]  the same, for a destroy of the whole stack
#   tofu-<stack> --apply [--allow-destroy] [--allow-parallel]
#                                  apply that saved plan, then write (or drop) facts
#   tofu-<stack> --up              test stacks: plan and apply in one step
#   tofu-<stack> --down            test stacks: destroy in one step, then the teardown check
#   tofu-<stack> --teardown-check  the state is empty and the stack's teardownChecks find nothing
#   tofu-<stack> --facts           write infra/<stack>/facts.json from the `facts` output
#   tofu-<stack> --cli <name> ...  a provider CLI of the stack (hcloud, flarectl, ...)
#   tofu-<stack> <tofu args>       a tofu command that only reads (show,
#                                  output, state list, ...); any other
#                                  needs TERRANIX_OWNER=1
#
# What apply refuses on a stack that is no test stack:
#   - on main, with uncommitted .nix, infra/ or flake.lock changes, with a
#     plan of another config or an old one
#   - from a branch that lacks origin/main: it would undo what merged since
#   - a plan that destroys or replaces something, without --allow-destroy
#     (the owner's word: the plan names each object)
#   - a plan that stops more than one machine (a resize), without
#     --allow-parallel: plan one with -target
#
# From the flake: STACK, CONFIG (the config.tf.json store path), TEST,
# HAS_FACTS, ENV_SCHEMA_DIR, RUNNER, VARLOCK, VARLOCK_PLUGINS, CLI_NAMES.
# From the caller:
# TERRANIX_PLAN_MAX_AGE (seconds, default 1800), TERRANIX_OWNER (1: the
# owner runs a tofu command that changes the stack or its state).

root="$(git rev-parse --show-toplevel)"
workdir="$root/.tofu/$STACK"
facts="infra/$STACK/facts.json"
meta="$workdir/tfplan.meta"
max_age="${TERRANIX_PLAN_MAX_AGE:-1800}"
mkdir -p "$workdir"
ln -sfn "$CONFIG" "$workdir/config.tf.json"
# varlock's plugins from the store, never from npm: the stack's
# .env.schema names this path (pkgs/varlock-plugins).
mkdir -p "$root/.devenv/state"
ln -sfn "$VARLOCK_PLUGINS" "$root/.devenv/state/varlock-plugins"

# NixOS: the 1Password app only talks to the setgid op wrapper.
if [ -x /run/wrappers/bin/op ]; then
  export PATH="/run/wrappers/bin:$PATH"
fi

branch="$(git -C "$root" branch --show-current)"
[ -n "$branch" ] || branch="detached-$(git -C "$root" rev-parse --short HEAD)"
# Test stacks record the branch that applied them (terraform_data.test_branch).
export TF_VAR_test_branch="$branch"
export TERRANIX_FACTS="$root/$facts"
export TERRANIX_ROOT="$root"

run() {
  (cd "$workdir" && "$VARLOCK" run --path "$root/$ENV_SCHEMA_DIR/" -- "$RUNNER" "$@")
}

need_test() {
  if [ "$TEST" != true ]; then
    echo "$1 is for test stacks only (infra.stacks.$STACK.test); use plan, then apply" >&2
    exit 1
  fi
}

# What is applied is what was committed on a branch.
gate_branch() {
  if [ "$branch" = main ]; then
    echo "$1 refuses on main: apply from the PR branch, commit facts.json there, then merge" >&2
    exit 1
  fi
  if ! git -C "$root" diff --quiet HEAD -- '*.nix' 'infra/**' flake.lock ":!$facts"; then
    echo "$1 refuses with uncommitted changes to .nix, infra/ or flake.lock: commit them, then plan again" >&2
    exit 1
  fi
  # A branch cut before the last merge would apply the old fleet and
  # undo that merge. Test stacks live on throwaway branches.
  if [ "$TEST" != true ] && git -C "$root" rev-parse -q --verify origin/main >/dev/null; then
    git -C "$root" fetch -q origin main 2>/dev/null || echo "warning: cannot fetch origin/main; comparing with the local copy" >&2
    if ! git -C "$root" merge-base --is-ancestor origin/main HEAD; then
      echo "$1 refuses: this branch lacks commits of origin/main, so it would undo what merged since. Merge or rebase onto origin/main, then plan again" >&2
      exit 1
    fi
  fi
}

# What a plan must not do unasked, on a stack that is no test stack
# (the runner wrote both lists at plan time).
gate_plan() {
  local destroy="$1" parallel="$2"
  [ "$TEST" != true ] || return 0
  if [ ! -f "$workdir/tfplan.destroys" ] || [ ! -f "$workdir/tfplan.serial" ]; then
    echo "apply refuses: the plan has no record of what it destroys; plan again" >&2
    exit 1
  fi
  if [ -s "$workdir/tfplan.destroys" ] && [ "$destroy" != true ]; then
    echo "apply refuses: the plan destroys or replaces" >&2
    sed 's/^/  /' "$workdir/tfplan.destroys" >&2
    echo "Show the owner; with their word: apply $STACK --allow-destroy" >&2
    exit 1
  fi
  if [ "$(wc -l <"$workdir/tfplan.serial")" -gt 1 ] && [ "$parallel" != true ]; then
    echo "apply refuses: the plan stops these machines at the same time" >&2
    sed 's/^/  /' "$workdir/tfplan.serial" >&2
    echo "One per apply: plan $STACK -target=<address>. All at once on purpose: apply $STACK --allow-parallel" >&2
    exit 1
  fi
}

# Stage the facts the runner wrote, or their removal after a destroy.
stage_facts() {
  if [ "$1" = destroy ]; then
    if git -C "$root" ls-files --error-unmatch "$facts" >/dev/null 2>&1; then
      git -C "$root" rm -q --cached "$facts"
      echo "$facts removed (the stack is destroyed); commit that if this branch merges"
    fi
  elif [ -f "$root/$facts" ]; then
    git -C "$root" add "$facts"
    echo "$facts written and staged: commit it on this branch"
  fi
}

plan() {
  local mode="$1"
  shift
  rm -f "$workdir/tfplan" "$meta"
  run plan "$mode" "$@"
  printf 'config=%s\ntime=%s\nmode=%s\nbranch=%s\n' "$CONFIG" "$(date +%s)" "$mode" "$branch" >"$meta"
  echo "== $STACK: $mode plan on $branch$([ "$TEST" = true ] && echo ' (test stack)')"
  echo "apply within ${max_age}s, with this config: apply $STACK"
}

case "${1:-}" in
  --plan)
    shift
    plan apply "$@"
    ;;
  --destroy)
    shift
    plan destroy "$@"
    ;;
  --apply)
    shift
    allow_destroy=false
    allow_parallel=false
    for arg in "$@"; do
      case "$arg" in
        --allow-destroy) allow_destroy=true ;;
        --allow-parallel) allow_parallel=true ;;
        *)
          echo "apply: unknown argument $arg (--allow-destroy, --allow-parallel)" >&2
          exit 2
          ;;
      esac
    done
    gate_branch apply
    if [ ! -f "$workdir/tfplan" ] || [ ! -f "$meta" ]; then
      echo "no saved plan: run 'plan $STACK' (or 'destroy $STACK') and read it first" >&2
      exit 1
    fi
    planned="$(sed -n 's/^config=//p' "$meta")"
    at="$(sed -n 's/^time=//p' "$meta")"
    mode="$(sed -n 's/^mode=//p' "$meta")"
    if [ "$planned" != "$CONFIG" ]; then
      echo "apply refuses: the stack's config changed since the plan; plan again" >&2
      exit 1
    fi
    age=$(($(date +%s) - at))
    if [ "$age" -gt "$max_age" ]; then
      echo "apply refuses: the plan is ${age}s old (max ${max_age}s); plan again" >&2
      exit 1
    fi
    # A destroy plan (`destroy <stack>`) is meant as a whole.
    [ "$mode" = destroy ] || gate_plan "$allow_destroy" "$allow_parallel"
    run apply "$mode"
    rm -f "$workdir/tfplan" "$meta"
    stage_facts "$mode"
    [ "$mode" != destroy ] || echo "next: teardown-check $STACK"
    ;;
  --up)
    need_test up
    gate_branch up
    rm -f "$workdir/tfplan" "$meta"
    run up
    stage_facts apply
    ;;
  --down)
    # No branch gate: tearing a test stack down must always be possible.
    need_test down
    rm -f "$workdir/tfplan" "$meta"
    run down
    stage_facts destroy
    ;;
  --teardown-check)
    run teardown-check
    ;;
  --cli)
    shift
    # Checked here, before any 1Password read.
    case " $CLI_NAMES " in
      *" ${1:-} "*) ;;
      *)
        echo "stack $STACK: cli <${CLI_NAMES// /|}> <args>" >&2
        exit 2
        ;;
    esac
    run cli "$@"
    ;;
  --facts)
    run facts
    stage_facts apply
    ;;
  *)
    # Only commands that read. apply, destroy, import, state mv/rm/push,
    # taint, force-unlock and the like skip every gate above: the
    # owner's, with TERRANIX_OWNER=1.
    case "${1:-} ${2:-}" in
      " " | "-help " | "--help " | "-version " | "--version " | "version "* | "validate "* | "show "* | "output "* | "providers "* | "graph "* | "init " | "state list"* | "state show"* | "state pull"*) ;;
      *)
        if [ "${TERRANIX_OWNER:-}" != 1 ]; then
          echo "tofu-$STACK: 'tofu $*' can change the stack or its state and skips the apply gates. Use plan and apply; the owner runs it with TERRANIX_OWNER=1" >&2
          exit 1
        fi
        ;;
    esac
    run tofu "$@"
    ;;
esac
