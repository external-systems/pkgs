# shellcheck shell=bash
# tofu-<stack>: the one entry to a stack. Gates run here, before any
# 1Password read; each verb then makes exactly one `varlock run` (one
# approval) of the runner (tofu-run.sh).
#
#   tofu-<stack> --plan [args]     init, plan saved to .tofu/<stack>/tfplan, summary
#   tofu-<stack> --destroy [args]  the same, for a destroy of the whole stack
#   tofu-<stack> --apply           apply that saved plan, then write (or drop) facts
#   tofu-<stack> --up              test stacks: plan and apply in one step
#   tofu-<stack> --down            test stacks: destroy in one step, then the teardown check
#   tofu-<stack> --teardown-check  the state is empty and the stack's teardownChecks find nothing
#   tofu-<stack> --facts           write infra/<stack>/facts.json from the `facts` output
#   tofu-<stack> --cli <name> ...  a provider CLI of the stack (hcloud, flarectl, ...)
#   tofu-<stack> <tofu args>       any other tofu command
#
# From the flake: STACK, CONFIG (the config.tf.json store path), TEST,
# HAS_FACTS, ENV_SCHEMA_DIR, RUNNER, VARLOCK, CLI_NAMES. From the caller:
# TERRANIX_PLAN_MAX_AGE (seconds, default 1800).

root="$(git rev-parse --show-toplevel)"
workdir="$root/.tofu/$STACK"
facts="infra/$STACK/facts.json"
meta="$workdir/tfplan.meta"
max_age="${TERRANIX_PLAN_MAX_AGE:-1800}"
mkdir -p "$workdir"
ln -sfn "$CONFIG" "$workdir/config.tf.json"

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
  if ! git -C "$root" diff --quiet HEAD -- '*.nix' 'infra/**' ":!$facts"; then
    echo "$1 refuses with uncommitted changes to .nix or infra/ files: commit them, then plan again" >&2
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
    run tofu "$@"
    ;;
esac
