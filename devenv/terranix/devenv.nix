# The org OpenTofu shell, imported next to org-pkgs/devenv by a repo with
# terranix stacks (infra/<stack>/default.nix, flakeModules.terranix):
#   imports: [org-pkgs/devenv, org-pkgs/devenv/terranix]
#
#   plan <stack> [args]    init, plan saved (encrypted) to .tofu/<stack>/tfplan,
#                          provider versions and a summary
#   destroy <stack>        plan the destroy of the whole stack (then `apply`)
#   apply <stack>          apply exactly that saved plan, then write (or,
#                          after a destroy, drop) facts.json
#   up <stack>             test stacks: plan and apply in one step
#   down <stack>           test stacks: destroy in one step, then teardown-check
#   teardown-check <stack> prove a destroyed stack left nothing: empty
#                          state plus the repo's org.terranix.teardownChecks
#   facts <stack>          write and stage infra/<stack>/facts.json
#   tofu <stack> <args>    any other tofu command on the stack
#   env-check [stack]      resolve the stack's .env.schema, values masked
#   state-check            prove the state bucket works with this repo's key
#
# Each verb is one call of the flake's tofu-<stack> wrapper, which runs
# the gates first and then one `varlock run` (one 1Password approval):
# the shell itself never holds a secret. apply refuses on main, with
# uncommitted .nix changes, and with a plan of another config or older
# than planMaxAge, so what is applied is what was reviewed on a PR
# branch, freshly planned.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.org.terranix;
  varlock = "${cfg.varlock}/bin/varlock";
  op = ''if [ -x /run/wrappers/bin/op ]; then export PATH="/run/wrappers/bin:$PATH"; fi'';

  # Parses <stack> and builds its wrapper once: $stack, $tofu, the
  # remaining args.
  stack = usage: ''
    cd "$DEVENV_ROOT"
    stack="''${1:?usage: ${usage}}"
    shift
    if [ ! -f "infra/$stack/default.nix" ]; then
      echo "no stack infra/$stack (stacks: $(find infra -mindepth 2 -maxdepth 2 -name default.nix -printf '%h ' | sed 's|infra/||g'))" >&2
      exit 1
    fi
    tofu="$(nix build --no-link --print-out-paths ".#tofu-$stack")/bin/tofu-$stack"
    export TERRANIX_PLAN_MAX_AGE=${toString cfg.planMaxAge}
  '';

  # The repo's provider checks for $stack; sets left=1 on a leftover.
  providerChecks = lib.concatStrings (lib.mapAttrsToList (stackName: checks: ''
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
    cfg.teardownChecks);

  verdict = ''
    if [ "$left" = 0 ]; then echo "teardown-check $stack: clean"; else echo "teardown-check $stack: something is left" >&2; exit 1; fi
  '';

  verb = usage: flag: ''
    ${stack usage}
    exec "$tofu" ${flag} "$@"
  '';
in {
  options.org.terranix = {
    varlock = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ../../pkgs/varlock/package.nix {};
      defaultText = lib.literalMD "org-pkgs' `varlock`, the one the tofu wrappers use";
      description = "varlock for env-check, state-check and a repo's own wrappers (provider CLIs).";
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
        Per stack, named shell commands `teardown-check <stack>` and
        `down <stack>` run after a destroy, in the repo root. Each must
        print nothing (blank lines aside): what it prints is something
        the destroy left. They run in the devenv shell, so the repo's
        credential wrappers (e.g. hcloud through varlock) work.
      '';
    };
  };

  config = {
    packages = [cfg.varlock pkgs.jq];

    scripts = {
      plan = {
        description = "plan <stack> [tofu args]: preview the changes and save them (encrypted) for apply";
        exec = verb "plan <stack>" "--plan";
      };

      destroy = {
        description = "destroy <stack>: plan the destroy of the whole stack, saved for `apply <stack>`";
        exec = verb "destroy <stack>" "--destroy";
      };

      apply = {
        description = "apply <stack>: apply the plan saved by `plan`/`destroy`, then write (or drop) its facts";
        exec = verb "apply <stack>" "--apply";
      };

      up = {
        description = "up <stack>: test stacks only: plan and apply in one step (one 1Password approval)";
        exec = verb "up <stack>" "--up";
      };

      down = {
        description = "down <stack>: test stacks only: destroy in one step, then the teardown check";
        exec = ''
          ${stack "down <stack>"}
          "$tofu" --down
          left=0
          ${providerChecks}
          ${verdict}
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
          ${providerChecks}
          ${verdict}
        '';
      };

      facts = {
        description = "facts <stack>: write and stage infra/<stack>/facts.json from the stack's `facts` output";
        exec = verb "facts <stack>" "--facts";
      };

      tofu = {
        description = "tofu <stack> <args>: any other OpenTofu command on a stack, with its credentials";
        exec = verb "tofu <stack> <args>" "";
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
