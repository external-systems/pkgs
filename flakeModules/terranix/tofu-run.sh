# shellcheck shell=bash
# The runner tofu-<stack> starts inside one `varlock run`, in
# .tofu/<stack>: everything a verb does with credentials, so each verb
# costs one 1Password approval.
#
#   plan <apply|destroy> [args]  init, provider versions, plan -out=tfplan, summary
#   apply <apply|destroy>        apply tfplan, then the facts (not after a destroy)
#   up                           plan apply + apply
#   down                         plan destroy + apply + teardown-check
#   teardown-check               the state is empty and the stack's
#                                teardownChecks print nothing
#   facts                        the `facts` output to $TERRANIX_FACTS
#   cli <name> <args>            a provider CLI of the stack's modules
#   tofu <args>                  any tofu command
#
# From the flake: STACK, TEST, HAS_FACTS, TEARDOWN_CHECKS, CLI. From
# tofu-<stack>: TERRANIX_ROOT, TERRANIX_FACTS, TF_VAR_test_branch.
branch="${TF_VAR_test_branch:-}"

init() {
  tofu init -input=false >/dev/null
  tofu version -json | jq -r '.provider_selections // {} | to_entries[] | "  provider \(.key) \(.value)"'
}

# Counts per action and resource type, read from the plan as JSON (kept
# in memory only: plan JSON holds sensitive values in clear).
summary() {
  jq -r '
    [.resource_changes[]? | select(.change.actions != ["no-op"] and .change.actions != ["read"])
      | "\(.change.actions | join("+")) \(.type)"]
    | group_by(.) | map("  \(length) \(.[0])") | .[]' <<<"$1"
  jq -r '
    [.resource_changes[]?.change.actions] as $a
    | "  total: \([$a[] | select(index("create"))] | length) to add, \([$a[] | select(. == ["update"])] | length) to change, \([$a[] | select(index("delete"))] | length) to destroy (\([$a[] | select(length == 2)] | length) of them replaced)"' <<<"$1"
}

# A test stack belongs to the branch that applied it: another branch's
# plan would change those servers, so it is refused. A destroy is
# always allowed.
check_branch() {
  [ "$TEST" = true ] || return 0
  local owner
  owner="$(jq -r '.prior_state.values.root_module.resources[]? | select(.address == "terraform_data.test_branch") | .values.input // empty' <<<"$1")"
  if [ -n "$owner" ] && [ "$owner" != "$branch" ]; then
    rm -f tfplan
    echo "refused: $STACK is up from branch '$owner', not '$branch'. Bring it down there first (down $STACK on that branch), or destroy it from here." >&2
    exit 3
  fi
}

plan() {
  local mode="$1" json
  shift
  init
  if [ "$mode" = destroy ]; then
    tofu plan -input=false -out=tfplan -destroy "$@"
  else
    tofu plan -input=false -out=tfplan "$@"
  fi
  json="$(tofu show -json tfplan)"
  [ "$mode" = destroy ] || check_branch "$json"
  echo
  echo "summary ($mode):"
  summary "$json"
}

facts() {
  if [ "$HAS_FACTS" != true ]; then
    echo "stack $STACK has no facts output: nothing to write"
    return 0
  fi
  tofu output -json facts | jq -S . >"$TERRANIX_FACTS"
}

apply() {
  tofu apply -input=false tfplan
  rm -f tfplan
  if [ "$1" = destroy ]; then
    rm -f "$TERRANIX_FACTS"
  else
    facts
  fi
}

# After a destroy: nothing in the state, nothing left at the providers.
# Runs in this approval, with the stack's credentials already loaded.
teardown_check() {
  local left=0 state err
  err="$(mktemp)"
  # A stack never applied has no state file: that is empty. Any other
  # error (credentials, network) fails the check, never passes it.
  if ! state="$(tofu state list 2>"$err")"; then
    if grep -q "No state file was found" "$err"; then
      state=""
    else
      cat "$err" >&2
      rm -f "$err"
      echo "teardown-check $STACK: cannot read the state" >&2
      exit 1
    fi
  fi
  rm -f "$err"
  if [ -n "$state" ]; then
    echo "state: still holds" >&2
    while read -r line; do echo "  $line"; done <<<"$state" >&2
    left=1
  else
    echo "state: empty"
  fi
  (cd "$TERRANIX_ROOT" && "$TEARDOWN_CHECKS") || left=1
  if [ "$left" != 0 ]; then
    echo "teardown-check $STACK: something is left" >&2
    exit 1
  fi
  echo "teardown-check $STACK: clean"
}

case "$1" in
  plan)
    shift
    plan "$@"
    ;;
  apply)
    apply "$2"
    ;;
  up)
    plan apply
    apply apply
    ;;
  down)
    plan destroy
    apply destroy
    teardown_check
    ;;
  teardown-check)
    tofu init -input=false >/dev/null
    teardown_check
    ;;
  facts)
    facts
    ;;
  tofu)
    shift
    exec tofu "$@"
    ;;
  cli)
    shift
    exec "$CLI" "$@"
    ;;
  *)
    echo "tofu-run: unknown verb '$1'" >&2
    exit 2
    ;;
esac
