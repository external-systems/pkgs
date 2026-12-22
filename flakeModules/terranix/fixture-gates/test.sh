# shellcheck shell=bash
# The apply gates of tofu-stack.sh and tofu-run.sh, run for real against
# a tofu that only prints canned plans (flake-parts/org-standard.nix,
# checks.terranix-gates). SCRIPTS is flakeModules/terranix.
set -euo pipefail

bin="$PWD/bin"
mkdir -p "$bin"
# tofu: `show -json tfplan` prints $FAKE_PLAN, `output` the facts.
cat >"$bin/tofu" <<'TOFU'
#!/usr/bin/env bash
case "$1" in
  plan) touch tfplan ;;
  show) cat "$FAKE_PLAN" ;;
  version) echo '{}' ;;
  output) if [ -n "${FAKE_OUTPUT_FAILS:-}" ]; then exit 1; fi; echo '{"machines":{}}' ;;
  *) echo "tofu $*" ;;
esac
TOFU
# varlock run --path <dir> -- <command>: no secrets here.
cat >"$bin/varlock" <<'VARLOCK'
#!/usr/bin/env bash
while [ "$1" != -- ]; do shift; done
shift
exec "$@"
VARLOCK
cat >"$bin/runner" <<RUNNER
#!/usr/bin/env bash
exec bash -euo pipefail $SCRIPTS/tofu-run.sh "\$@"
RUNNER
# The build sandbox has no /usr/bin/env.
sed -i "1s|.*|#!$(command -v bash)|" "$bin"/*
chmod +x "$bin"/*
export PATH="$bin:$PATH"

export STACK=prod HAS_FACTS=true ENV_SCHEMA_DIR=infra CLI_NAMES="" TEARDOWN_CHECKS=true CLI=true
export RUNNER="$bin/runner" VARLOCK="$bin/varlock" CONFIG="$PWD/config.tf.json" VARLOCK_PLUGINS="$PWD/plugins"
export SERIAL="$PWD/serial.json"
echo '{"hcloud_server":["server_type"]}' >"$SERIAL"
touch "$CONFIG"
stack() { bash -euo pipefail "$SCRIPTS/tofu-stack.sh" "$@"; }
# A plan that holds state ($1: resource_changes as JSON).
planned() {
  echo "{\"prior_state\":{\"values\":{\"root_module\":{\"resources\":[{\"mode\":\"managed\",\"address\":\"hcloud_server.a\"}]}}},\"resource_changes\":$1}" >"$PWD/plan.json"
  export FAKE_PLAN="$PWD/plan.json"
}
refused() {
  if "$@" >out 2>err; then
    echo "not refused: $*" >&2
    exit 1
  fi
}
change() { echo "{\"address\":\"$1\",\"type\":\"${1%%.*}\",\"change\":{\"actions\":$2,\"before\":$3,\"after\":$4}}"; }

git init -q -b main repo
cd repo
git config user.name test
git config user.email test@example.org
mkdir -p infra/prod
echo '_: {}' >infra/prod/default.nix
echo '{}' >flake.lock
echo '{}' >flake.nix
# The test's own files and the workdir, as in a real repo.
printf '.tofu/\n.devenv/\nout\nerr\nplan.json\n' >.gitignore
git add -A
git commit -q -m one
git update-ref refs/remotes/origin/main HEAD
export TEST=false

echo "== refused on main"
planned '[]'
stack --plan >/dev/null
refused stack --apply
grep -q "refuses on main" err

git switch -q -c work
echo "== a plan without changes applies and writes the facts"
stack --plan >/dev/null
stack --apply >/dev/null 2>&1
test "$(cat infra/prod/facts.json)" = '{
  "machines": {}
}'
git commit -q -m facts

echo "== a failed facts read keeps the old file"
refused env FAKE_OUTPUT_FAILS=1 bash -euo pipefail "$SCRIPTS/tofu-stack.sh" --facts
grep -q machines infra/prod/facts.json

echo "== a destroy or replace needs --allow-destroy"
planned "[$(change hcloud_server.a '["delete","create"]' '{}' '{}')]"
stack --plan >out
grep -q "destroys or replaces:" out
refused stack --apply
grep -q "hcloud_server.a" err
stack --apply --allow-destroy >/dev/null 2>&1

echo "== two resizes at once need --allow-parallel, one does not"
one="$(change hcloud_server.a '["update"]' '{"server_type":"cx43","labels":{}}' '{"server_type":"cx53","labels":{}}')"
two="$(change hcloud_server.b '["update"]' '{"server_type":"cx43"}' '{"server_type":"cx53"}')"
label="$(change hcloud_server.c '["update"]' '{"server_type":"cx43","labels":{}}' '{"server_type":"cx43","labels":{"a":"b"}}')"
planned "[$one,$two,$label]"
stack --plan >/dev/null
refused stack --apply
grep -q "stops these machines" err
if grep -q hcloud_server.c err; then exit 1; fi
stack --apply --allow-parallel >/dev/null 2>&1
planned "[$one,$label]"
stack --plan >/dev/null
stack --apply >/dev/null 2>&1

echo "== uncommitted flake.lock"
planned '[]'
stack --plan >/dev/null
echo '{"a":1}' >flake.lock
refused stack --apply
grep -q "flake.lock" err
git checkout -q flake.lock

echo "== a branch that lacks origin/main"
git switch -q main
echo more >file
git add -A
git commit -q -m two
git update-ref refs/remotes/origin/main HEAD
git switch -q work
refused stack --apply
grep -q "lacks commits of origin/main" err
git merge -q main

echo "== committed facts, empty state"
echo '{"resource_changes":[]}' >"$FAKE_PLAN"
refused stack --plan
grep -q "the state of prod is empty" err

echo "== tofu commands that change things are the owner's"
planned '[]'
for command in "apply -auto-approve" "destroy" "import a b" "state rm a" "state mv a b" "force-unlock x" "taint a" "-chdir=/tmp apply"; do
  # shellcheck disable=SC2086
  refused stack $command
  grep -q "TERRANIX_OWNER=1" err
done
stack state list | grep -qx "tofu state list"
stack output -json facts >/dev/null
TERRANIX_OWNER=1 stack state rm a | grep -qx "tofu state rm a"

echo "== a test stack is brought down without a word"
export TEST=true
planned "[$(change hcloud_server.a '["delete"]' '{}' 'null')]"
stack --plan >/dev/null
stack --apply >/dev/null 2>&1
