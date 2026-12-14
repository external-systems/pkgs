# The org OpenTofu shell, imported next to org-pkgs/devenv by a repo with
# terranix stacks (infra/<stack>/default.nix, flakeModules.terranix):
#   imports: [org-pkgs/devenv, org-pkgs/devenv/terranix]
#
#   plan <stack> [args]   init, then plan saved (encrypted) to .tofu/<stack>/tfplan,
#                         stamped with the commit and time, and a summary
#   destroy <stack>       plan the destroy of the whole stack (then `apply`)
#   apply <stack>         apply exactly that saved plan,
#                         then `facts` (or, after a destroy, drop facts.json)
#   teardown-check <stack> prove a destroyed stack left nothing: empty
#                         state plus the repo's org.terranix.teardownChecks
#   facts <stack>         write and stage infra/<stack>/facts.json (if the
#                         stack has a `facts` output)
#   tofu <stack> <args>   any other tofu command on the stack
#   env-check [stack]     resolve the stack's .env.schema, values masked
#   state-check           prove the state bucket works with this repo's key
#
# Every run reads its credentials from 1Password through varlock inside
# the flake's tofu-<stack> wrapper: the shell itself never holds a
# secret. apply refuses on main, with uncommitted .nix changes, and with
# a plan made at another commit or older than planMaxAge, so what is
# applied is what was reviewed on a PR branch, freshly planned.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.org.terranix;
  inherit (pkgs.stdenv.hostPlatform) system;
  varlock = "bunx varlock@${cfg.varlockVersion}";
  op = ''if [ -x /run/wrappers/bin/op ]; then export PATH="/run/wrappers/bin:$PATH"; fi'';

  # Parses <stack>, builds its wrapper once, leaves $stack, $tofu and
  # the remaining args.
  stack = usage: ''
    cd "$DEVENV_ROOT"
    stack="''${1:?usage: ${usage}}"
    shift
    if [ ! -f "infra/$stack/default.nix" ]; then
      echo "no stack infra/$stack (stacks: $(find infra -mindepth 2 -maxdepth 2 -name default.nix -printf '%h ' | sed 's|infra/||g'))" >&2
      exit 1
    fi
    tofu="$(nix build --no-link --print-out-paths ".#tofu-$stack")/bin/tofu-$stack"
    meta=".tofu/$stack/tfplan.meta"
  '';

  isTest = ''[ "$(nix eval --json ".#legacyPackages.${system}.infra.$stack.settings.test" 2>/dev/null)" = true ]'';

  # Counts per action and resource type from a plan's text (no second
  # tofu run, so no second 1Password approval).
  summary = ''
    sed 's/\x1b\[[0-9;]*m//g' "$out" |
      sed -nE 's/^ *# ([a-z0-9_]+)\.[^ ]+ (will be|must be) (created|destroyed|updated in-place|replaced|read during apply).*/\3 \1/p' |
      sort | uniq -c | sed 's/^/  /'
    sed 's/\x1b\[[0-9;]*m//g' "$out" | grep -E '^(Plan:|No changes)' | sed 's/^/  /' || true
  '';

  plan = mode: ''
    ${stack "plan <stack>"}
    out="$(mktemp)"
    trap 'rm -f "$out"' EXIT
    rm -f "$meta"
    "$tofu" init -input=false >/dev/null
    set +e
    "$tofu" plan -out=tfplan ${
      if mode == "destroy"
      then "-destroy "
      else ""
    }"$@" | tee "$out"
    rc="''${PIPESTATUS[0]}"
    set -e
    [ "$rc" = 0 ] || exit "$rc"
    mode=${mode}
    case " $* " in *" -destroy "*) mode=destroy ;; esac
    printf 'commit=%s\ntime=%s\nmode=%s\n' "$(git rev-parse HEAD)" "$(date +%s)" "$mode" > "$meta"
    echo
    echo "== $stack: $mode plan at $(git rev-parse --short HEAD)$(if ${isTest}; then echo ' (test stack)'; fi)"
    ${summary}
    echo "apply within ${toString cfg.planMaxAge}s and at this commit: apply $stack"
  '';
in {
  options.org.terranix = {
    varlockVersion = lib.mkOption {
      type = lib.types.str;
      default = "1.24.0";
      description = "varlock release for env-check and state-check. Keep in step with the flake's infra.varlockVersion.";
    };
    planMaxAge = lib.mkOption {
      type = lib.types.ints.positive;
      default = 1800;
      description = "Seconds a saved plan stays applicable; `apply` refuses an older one.";
    };
    teardownChecks = lib.mkOption {
      type = lib.types.attrsOf (lib.types.attrsOf lib.types.str);
      default = {};
      example = lib.literalExpression ''{clan-test.servers = "hcloud server list -o noheader -l stack=clan-test";}'';
      description = ''
        Per stack, named shell commands `teardown-check <stack>` runs
        after a destroy, in the repo root. Each must print nothing (blank
        lines aside): what it prints is something the destroy left.
        They run in the devenv shell, so the repo's credential wrappers
        (e.g. hcloud through varlock) work.
      '';
    };
  };

  config = {
    packages = [pkgs.bun pkgs.jq];

    scripts = {
      plan = {
        description = "plan <stack> [tofu args]: preview the changes and save them (encrypted) for apply";
        exec = plan "apply";
      };

      destroy = {
        description = "destroy <stack>: plan the destroy of the whole stack, saved for `apply <stack>`";
        exec = plan "destroy";
      };

      apply = {
        description = "apply <stack>: apply the plan saved by `plan`/`destroy`, then write (or drop) its facts";
        exec = ''
          ${stack "apply <stack>"}
          if [ "$(git branch --show-current)" = main ]; then
            echo "apply refuses on main: apply from the PR branch, commit facts.json there, then merge" >&2
            exit 1
          fi
          if ! git diff --quiet HEAD -- '*.nix' 'infra/**' ':!infra/*/facts.json'; then
            echo "apply refuses with uncommitted changes to .nix or infra/ files: commit what was reviewed, then plan again" >&2
            exit 1
          fi
          if [ ! -f ".tofu/$stack/tfplan" ] || [ ! -f "$meta" ]; then
            echo "no saved plan: run 'plan $stack' (or 'destroy $stack') and read it first" >&2
            exit 1
          fi
          planned="$(sed -n 's/^commit=//p' "$meta")"
          at="$(sed -n 's/^time=//p' "$meta")"
          mode="$(sed -n 's/^mode=//p' "$meta")"
          if [ "$planned" != "$(git rev-parse HEAD)" ]; then
            echo "apply refuses: the plan was made at $(git rev-parse --short "$planned" 2>/dev/null || echo "$planned"), HEAD is $(git rev-parse --short HEAD); plan again" >&2
            exit 1
          fi
          age=$(( $(date +%s) - at ))
          if [ "$age" -gt ${toString cfg.planMaxAge} ]; then
            echo "apply refuses: the plan is ''${age}s old (max ${toString cfg.planMaxAge}s); plan again" >&2
            exit 1
          fi
          "$tofu" apply tfplan
          rm -f ".tofu/$stack/tfplan" "$meta"
          if [ "$mode" = destroy ]; then
            if [ -e "infra/$stack/facts.json" ]; then
              git rm -q --cached --ignore-unmatch "infra/$stack/facts.json"
              rm -f "infra/$stack/facts.json"
              echo "infra/$stack/facts.json removed (the stack is destroyed); commit that if this branch merges"
            fi
            echo "next: teardown-check $stack"
          else
            facts "$stack"
          fi
        '';
      };

      teardown-check = {
        description = "teardown-check <stack>: after a destroy, prove nothing is left (empty state, plus the repo's teardownChecks)";
        exec = ''
          ${stack "teardown-check <stack>"}
          left=0
          state="$("$tofu" state list 2>&1 | grep -v '^\s*$' || true)"
          if [ -n "$state" ]; then
            echo "state: still holds" >&2
            echo "$state" | sed 's/^/  /' >&2
            left=1
          else
            echo "state: empty"
          fi
          ${lib.concatStrings (lib.mapAttrsToList (stackName: checks: ''
              if [ "$stack" = ${lib.escapeShellArg stackName} ]; then
                ${lib.concatStrings (lib.mapAttrsToList (check: cmd: ''
                  found="$( (${cmd}) 2>&1 | grep -v '^\s*$' || true)"
                  if [ -n "$found" ]; then
                    echo ${lib.escapeShellArg "${check}: left"} >&2
                    echo "$found" | sed 's/^/  /' >&2
                    left=1
                  else
                    echo ${lib.escapeShellArg "${check}: none"}
                  fi
                '')
                checks)}
              fi
            '')
            cfg.teardownChecks)}
          if [ "$left" = 0 ]; then echo "teardown-check $stack: clean"; else echo "teardown-check $stack: something is left" >&2; exit 1; fi
        '';
      };

      facts = {
        description = "facts <stack>: write and stage infra/<stack>/facts.json from the stack's `facts` output";
        exec = ''
          ${stack "facts <stack>"}
          tmp="$(mktemp)"
          trap 'rm -f "$tmp"' EXIT
          "$tofu" output -json > "$tmp"
          if ! jq -e 'has("facts")' "$tmp" >/dev/null; then
            echo "stack $stack has no facts output: nothing to write"
            exit 0
          fi
          jq -S '.facts.value' "$tmp" > "infra/$stack/facts.json"
          git add "infra/$stack/facts.json"
          echo "infra/$stack/facts.json written and staged: commit it on this branch"
        '';
      };

      tofu = {
        description = "tofu <stack> <args>: any other OpenTofu command on a stack, with its credentials";
        exec = ''
          ${stack "tofu <stack> <args>"}
          exec "$tofu" "$@"
        '';
      };

      env-check = {
        description = "env-check [stack]: resolve the stack's .env.schema through 1Password, secrets masked";
        exec = ''
          cd "$DEVENV_ROOT"
          ${op}
          dir=infra
          if [ -n "''${1:-}" ] && [ -f "infra/$1/.env.schema" ]; then dir="infra/$1"; fi
          ${varlock} load --path "$dir/"
        '';
      };

      state-check = {
        description = "state-check: prove the state bucket's versioning, this repo's prefix and the lock, with the repo's own key (changes nothing lasting)";
        exec = ''
          cd "$DEVENV_ROOT"
          ${op}
          checker="$(nix build --no-link --print-out-paths .#state-check)/bin/state-check"
          ${varlock} run --path infra/ -- "$checker"
        '';
      };
    };

    # Secrets load through varlock, not devenv's dotenv.
    dotenv.disableHint = true;
  };
}
