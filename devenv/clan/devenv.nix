# The org clan shell, imported next to org-pkgs/devenv by every clan repo
# (home, the infra clans):
#   imports: [org-pkgs/devenv, org-pkgs/devenv/clan]
#
#   clan ...               the clan CLI (the flake's packages.clan-cli,
#                          flakeModules.clan) with the repo's root
#                          .env.schema loaded by `varlock run`: the sops
#                          admin key reaches clan only, one 1Password
#                          approval per call
#   deploy [--switch] <m>  build a machine, then change it: boot and
#                          reboot (default) or clan machines update
#                          (--switch); check it runs the new system
#                          (deploy.sh)
#
# On entry it builds clan-cli into $DEVENV_STATE/clan-cli and copies the
# repo's admin SSH public keys (keys/*.pub) to
# ~/.cache/org-clan-keys/<sha256 of the file>.pub with mode 0600, the
# name flakeModules.infra-clan writes into each deploy address: ssh
# ignores a key file others can read, and the 1Password agent holds more
# keys than sshd lets a client try, so every address names its one key.
# A pre-push hook runs `clan vars check`.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.org.clan;
  clanCli = "${config.devenv.state}/clan-cli/bin/clan";
  op = ''if [ -x /run/wrappers/bin/op ]; then export PATH="/run/wrappers/bin:$PATH"; fi'';
in {
  options.org.clan = {
    varlock = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ../../pkgs/varlock/package.nix {};
      defaultText = lib.literalMD "org-pkgs' `varlock`";
      description = "varlock for the `clan` script.";
    };
    keysDir = lib.mkOption {
      type = lib.types.str;
      default = "keys";
      description = "Directory (from the repo root) of the admin SSH public keys copied to ~/.cache/org-clan-keys on entry.";
    };
  };

  config = {
    packages = [cfg.varlock pkgs.jq pkgs.nixos-rebuild-ng];

    scripts = {
      clan = {
        description = "The clan CLI with the repo's .env.schema (the sops admin key) from 1Password (varlock run)";
        exec = ''
          ${op}
          exec ${cfg.varlock}/bin/varlock run -- ${clanCli} "$@"
        '';
      };
      deploy = {
        description = "deploy [--switch] <machine>...: per machine: build it, then boot and reboot (default) or clan machines update (--switch), and check it runs the new system";
        exec = builtins.readFile ./deploy.sh;
      };
    };

    # A push with missing or stale clan vars fails here (CI only checks
    # that the files exist). An absolute path: agents push from a plain
    # shell.
    git-hooks.hooks.clan-vars-check = {
      enable = true;
      name = "clan vars check";
      entry = "${clanCli} vars check";
      pass_filenames = false;
      stages = ["pre-push"];
    };

    enterShell = ''
      export CLAN_DIR="$DEVENV_ROOT"
      # clan-cli at the flake's clan-core pin; the out-link keeps it from
      # being garbage-collected.
      if nix build "$DEVENV_ROOT#clan-cli" --out-link "$DEVENV_STATE/clan-cli"; then
        if [ -n "''${BASH_VERSION:-}" ] && [ -f "$DEVENV_STATE/clan-cli/share/bash-completion/completions/clan" ]; then
          # shellcheck disable=SC1091
          source "$DEVENV_STATE/clan-cli/share/bash-completion/completions/clan"
          # Tab completes with the real binary, not the `clan` script:
          # argcomplete answers on fd 8, which `varlock run` does not
          # pass on, and the script would read 1Password on every Tab.
          _clan_complete() { _python_argcomplete "$DEVENV_STATE/clan-cli/bin/clan" "$2" "$3"; }
          complete -o nospace -o default -o bashdefault -F _clan_complete clan
        fi
      fi
      # Admin public keys where ssh accepts them (mode 0600), named by
      # their hash as the deploy addresses name them.
      if [ -d "$DEVENV_ROOT/${cfg.keysDir}" ]; then
        mkdir -p "$HOME/.cache/org-clan-keys"
        for key in "$DEVENV_ROOT/${cfg.keysDir}"/*.pub; do
          [ -e "$key" ] || continue
          install -m600 "$key" "$HOME/.cache/org-clan-keys/$(sha256sum "$key" | cut -d' ' -f1).pub"
        done
      fi
    '';

    # Secrets load through varlock (the scripts), not devenv's dotenv.
    dotenv.disableHint = true;
  };
}
