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
#                          state plus the stack's infra.stacks.<stack>.teardownChecks
#   facts <stack>          write and stage infra/<stack>/facts.json
#   tofu <stack> <args>    any other tofu command on the stack
#   cli <stack> <name> ... a provider CLI of the stack (hcloud, aws,
#                          flarectl) with its credentials
#   image-upload <stack>   build the org NixOS image and upload it to the
#                          stack's Hetzner Cloud project
#   plan-all               plan every stack, in dependency order
#   up-all, down-all       every test stack: up in dependency order,
#                          down in reverse
#   env-check [stack]      resolve the stack's .env.schema, values masked
#   state-check [stack]    prove the state bucket works with the repo's key,
#                          or for a stack with its environment's key
#   op-bootstrap <env>     make the environment's missing 1Password items
#                          (flake: infra.secrets.<env>); the owner runs it
#
# Each verb is one call of the flake's tofu-<stack> wrapper, which runs
# the gates first and then one `varlock run` (one 1Password approval,
# also for `down` and `teardown-check`, whose provider checks run inside it):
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

  # Runs "$@" <stack> for the stacks of legacyPackages.infraOrder that
  # pass the jq filter $1, in apply order ($2 = reverse: backwards).
  # Each stack is its own varlock run, so its own approval. A failure
  # stops the rest, except going down: every stack is still tried, so
  # one stuck stack does not leave the others up.
  each = filter: direction: command: let
    stop = lib.optionalString (command != "down") "break";
  in ''
    cd "$DEVENV_ROOT"
    system="$(nix eval --raw --impure --expr builtins.currentSystem)"
    names="$(nix eval --json ".#legacyPackages.$system.infraOrder" | jq -r '[.[] | select(${filter}) | .name] | ${direction} | .[]')"
    if [ -z "$names" ]; then echo "no stack matches"; exit 0; fi
    echo "stacks, in order: $(echo "$names" | tr '\n' ' ')"
    failed=""
    for name in $names; do
      echo "== ${command} $name"
      if ! ${command} "$name"; then
        failed="$failed $name"
        ${stop}
      fi
    done
    if [ -n "$failed" ]; then
      echo "${command} failed for:$failed" >&2
      exit 1
    fi
  '';

  verb = usage: flag: ''
    ${stack usage}
    exec "$tofu" ${flag} "$@"
  '';
in {
  imports = [
    (lib.mkRemovedOptionModule ["org" "terranix" "teardownChecks"] "set infra.stacks.<stack>.teardownChecks in the flake instead: the checks now run inside the stack's own approval")
  ];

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
  };

  config = {
    packages = [cfg.varlock pkgs.jq pkgs.age];

    scripts = {
      # The owner's, never an agent's: it creates 1Password items.
      op-bootstrap = {
        description = "op-bootstrap <environment>: make the environment's missing 1Password items (infra.secrets), printing no secret; skips those that exist";
        exec = ''
          ${op}
          ${builtins.readFile ./op-bootstrap.sh}
        '';
      };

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
        description = "down <stack>: test stacks only: destroy in one step, then the teardown check (one 1Password approval)";
        exec = verb "down <stack>" "--down";
      };

      teardown-check = {
        description = "teardown-check <stack>: after a destroy, prove nothing is left: empty state and the stack's teardownChecks (one 1Password approval)";
        exec = verb "teardown-check <stack>" "--teardown-check";
      };

      facts = {
        description = "facts <stack>: write and stage infra/<stack>/facts.json from the stack's `facts` output";
        exec = verb "facts <stack>" "--facts";
      };

      tofu = {
        description = "tofu <stack> <args>: any other OpenTofu command on a stack, with its credentials";
        exec = verb "tofu <stack> <args>" "";
      };

      plan-all = {
        description = "plan-all: plan every stack in dependency order (one 1Password approval per stack)";
        exec = each "true" "." "plan";
      };

      up-all = {
        description = "up-all: bring every test stack up, in dependency order (one 1Password approval per stack)";
        exec = each ".test" "." "up";
      };

      down-all = {
        description = "down-all: bring every test stack down, in reverse order, each with its teardown check";
        exec = each ".test" "reverse" "down";
      };

      image-upload = {
        description = "image-upload <stack> [x86_64|aarch64 ...]: build the org NixOS image and upload it to the stack's Hetzner Cloud project as a labelled snapshot (a temporary server; one 1Password approval per architecture)";
        exec = ''
          ${stack "image-upload <stack> [x86_64|aarch64 ...]"}
          ${op}
          system="$(nix eval --raw --impure --expr builtins.currentSystem)"
          if [ $# -gt 0 ]; then
            archs="$*"
          else
            archs="$(jq -r '.imageArchs | join(" ")' "$(dirname "$tofu")/../share/terranix/settings.json")"
          fi
          if [ -z "$archs" ]; then
            echo "stack $stack boots no org image (infra.hcloud.orgImage); name the architectures to upload anyway" >&2
            exit 1
          fi
          dir=infra
          if [ -f "infra/$stack/.env.schema" ]; then dir="infra/$stack"; fi
          # The image and its uploader come from the org-pkgs this repo pins.
          upload="$(nix build --no-link --print-out-paths --inputs-from . "org-pkgs#packages.$system.nixos-image-hcloud-upload")/bin/nixos-image-hcloud-upload"
          for arch in $archs; do
            case "$arch" in
              x86_64) hetzner=x86 ;;
              aarch64) hetzner=arm ;;
              *)
                echo "unknown architecture $arch (x86_64, aarch64)" >&2
                exit 1
                ;;
            esac
            echo "== building the $arch image"
            image="$(nix build --no-link --print-out-paths --inputs-from . "org-pkgs#packages.$arch-linux.nixos-image-hcloud")"
            echo "== checking what it holds"
            nix build --no-link --inputs-from . "org-pkgs#packages.$arch-linux.nixos-image-hcloud-check"
            echo "== uploading it to the project of $stack"
            ${varlock} run --path "$dir/" -- "$upload" "$image" "$hetzner"
          done
        '';
      };

      cli = {
        description = "cli <stack> <name> <args>: a provider CLI of the stack's modules (hcloud, flarectl) with its credentials";
        exec = verb "cli <stack> <name> <args>" "--cli";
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
        description = "state-check [stack]: prove the state bucket's versioning, the prefix and the lock, with the repo's own key or, for a stack, its environment's key (changes nothing lasting)";
        exec = ''
          cd "$DEVENV_ROOT"
          ${op}
          checker="$(nix build --no-link --print-out-paths .#state-check)/bin/state-check"
          dir=infra
          environment=""
          if [ -n "''${1:-}" ]; then
            if [ ! -f "infra/$1/default.nix" ]; then
              echo "no stack infra/$1" >&2
              exit 1
            fi
            if [ -f "infra/$1/.env.schema" ]; then dir="infra/$1"; fi
            system="$(nix eval --raw --impure --expr builtins.currentSystem)"
            environment="$(nix eval --raw ".#legacyPackages.$system.infra.$1.settings.environment" --apply 'e: if e == null then "" else e')"
          fi
          ${varlock} run --path "$dir/" -- "$checker" "$environment"
        '';
      };
    };

    # Secrets load through varlock, not devenv's dotenv.
    dotenv.disableHint = true;
  };
}
