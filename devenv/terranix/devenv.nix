# The org OpenTofu shell, imported next to org-pkgs/devenv by a repo with
# terranix stacks (infra/<stack>/default.nix, flakeModules.terranix):
#   imports: [org-pkgs/devenv, org-pkgs/devenv/terranix]
#
#   plan <stack> [args]   init, then plan saved (encrypted) to .tofu/<stack>/tfplan
#   apply <stack>         apply exactly that saved plan, then `facts`
#   facts <stack>         write and stage infra/<stack>/facts.json (if the
#                         stack has a `facts` output)
#   tofu <stack> <args>   any other tofu command on the stack
#   env-check [stack]     resolve the stack's .env.schema, values masked
#   bootstrap-state       make the state bucket and prove its lock (once)
#
# Every run reads its credentials from 1Password through varlock inside
# the flake's tofu-<stack> wrapper: the shell itself never holds a
# secret. apply refuses on main and with uncommitted .nix changes, so
# what is applied is what was reviewed on a PR branch.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.org.terranix;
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
  '';
in {
  options.org.terranix.varlockVersion = lib.mkOption {
    type = lib.types.str;
    default = "1.24.0";
    description = "varlock release for env-check and bootstrap-state. Keep in step with the flake's infra.varlockVersion.";
  };

  config = {
    packages = [pkgs.bun pkgs.jq];

    scripts = {
      plan = {
        description = "plan <stack> [tofu args]: preview the changes and save them (encrypted) for apply";
        exec = ''
          ${stack "plan <stack>"}
          "$tofu" init -input=false >/dev/null
          "$tofu" plan -out=tfplan "$@"
        '';
      };

      apply = {
        description = "apply <stack>: apply the plan saved by `plan <stack>` (owner only), then write its facts";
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
          if [ ! -f ".tofu/$stack/tfplan" ]; then
            echo "no saved plan: run 'plan $stack' and read it first" >&2
            exit 1
          fi
          "$tofu" apply tfplan
          rm -f ".tofu/$stack/tfplan"
          facts "$stack"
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

      bootstrap-state = {
        description = "Make the state bucket and prove its lock (once, owner only)";
        exec = ''
          cd "$DEVENV_ROOT"
          ${op}
          ${varlock} run --path infra/ -- nix run .#bootstrap-state
        '';
      };
    };

    # Secrets load through varlock, not devenv's dotenv.
    dotenv.disableHint = true;
  };
}
