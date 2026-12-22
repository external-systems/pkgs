# An infra clan's clan, from its fleet and facts (flakeModules.terranix's
# infra.join), so the repo writes no inventory by hand:
#   clan.meta.name            the fleet's meta.name
#   clan.inventory.machines   every fleet machine with its tags and, once
#                             its facts exist, its deploy address:
#                             root@<ipv4, else [ipv6]>, with the admin key
#                             of its stack's environment
#                             (?IdentityFile=~/.cache/org-clan-keys/<sha256>.pub
#                             &IdentitiesOnly=yes&StrictHostKeyChecking=accept-new;
#                             org-pkgs/devenv/clan puts the file there)
#   clan.machines.<name>      the provider's NixOS module
#                             (infra.clan.providerModules; hcloud: org-pkgs
#                             nixosModules.hcloud-machine), the hostname,
#                             nixpkgs.hostPlatform from the machine's arch,
#                             and root's SSH key: the admin key the deploy
#                             address names
#   flake.lib.infra           the join (a default: a repo may set its own)
#   checks.clan-core-pin      with a `clanServices` input: this flake's
#                             clan-core is the one clanServices locks and
#                             tests against
# Imports flakeModules.clan. Import next to
# inputs.clan-core.flakeModules.default and org-pkgs' flakeModules.default.
{orgInputs}: {
  config,
  inputs,
  lib,
  ...
}: let
  inherit (lib) mkOption types;
  cfg = config.infra.clan;
  inherit (config.infra) join stacks;

  # The admin keys of a machine's stack environment (null: "default"):
  # the first is the one the deploy address names, all of them get in.
  keysOf = m: let
    env = stacks.${m.stack}.environment or null;
    name =
      if env == null
      then "default"
      else env;
  in
    cfg.adminKeys.${name} or (throw "machine of stack ${m.stack}: no infra.clan.adminKeys.${name} (keys/${name}.pub)");

  address = facts:
    if facts.ipv4 != null
    then facts.ipv4
    else "[${facts.ipv6}]";

  # The clan-core clanServices locks, read from its own flake.lock: this
  # flake's `follows` replaces it, so the inputs alone cannot tell.
  servicesLock = lib.importJSON "${inputs.clanServices}/flake.lock";
  tested = servicesLock.nodes.${servicesLock.nodes.${servicesLock.root}.inputs.clan-core}.locked;
in {
  imports = [./clan.nix];

  options.infra.clan = {
    adminKeys = mkOption {
      type = types.attrsOf (types.coercedTo types.path lib.singleton (types.nonEmptyListOf types.path));
      default = {};
      example = lib.literalExpression "{ prod = [../keys/prod.pub ../keys/prod-old.pub]; }";
      description = ''
        Per environment (a stack's `environment`; "default" for stacks
        without one), the admin SSH public keys: one file, or a list.
        Every machine accepts all of them for root; the deploy addresses
        name the first. A list is how a key changes without a lockout:
        put the new key first and keep the old one until every machine
        was deployed, then drop it. The private halves live in
        1Password, served by its SSH agent. Keep the files in keys/
        (org-pkgs/devenv/clan copies keys/*.pub where ssh accepts them).
      '';
    };
    providerModules = mkOption {
      type = types.attrsOf types.deferredModule;
      default = {hcloud = orgInputs.self.nixosModules.hcloud-machine;};
      defaultText = lib.literalMD "`{ hcloud = org-pkgs.nixosModules.hcloud-machine; }`";
      description = "Per provider, the NixOS module every machine of that provider imports.";
    };
    machineModules = mkOption {
      type = types.listOf types.deferredModule;
      default = [];
      description = "NixOS modules every machine imports (the repo's own base).";
    };
  };

  config = lib.mkIf (config.infra.fleet.meta.name != null) {
    flake.lib.infra = lib.mkDefault join;

    # clan-core and clanServices move together: a clan-core that
    # clanServices never tested fails here, not on a machine.
    perSystem = {pkgs, ...}: {
      checks = lib.optionalAttrs (inputs ? clanServices && inputs ? clan-core) {
        clan-core-pin = pkgs.runCommand "clan-core-pin" {} (
          if tested.narHash == inputs.clan-core.narHash
          then ''touch "$out"''
          else ''
            echo ${lib.escapeShellArg "This flake locks another clan-core than its clanServices input tests against (${tested.rev or tested.url or tested.narHash}). Pin clan-core to that revision, or update clanServices in the same change."} >&2
            exit 1
          ''
        );
      };
    };

    clan = {
      meta.name = join.fleet.meta.name;

      inventory.machines = lib.mapAttrs (_: m:
        {inherit (m.intent) tags;}
        # Until the first apply there is no address to deploy to.
        // lib.optionalAttrs (m.facts != null) {
          deploy.targetHost = "root@${address m.facts}?IdentityFile=~/.cache/org-clan-keys/${builtins.hashFile "sha256" (lib.head (keysOf m.intent))}.pub&IdentitiesOnly=yes&StrictHostKeyChecking=accept-new";
        })
      join.machines;

      machines =
        lib.mapAttrs (name: m: {
          imports =
            [(cfg.providerModules.${m.intent.provider} or (throw "machine ${name}: no infra.clan.providerModules.${m.intent.provider}"))]
            ++ cfg.machineModules;
          networking.hostName = name;
          nixpkgs.hostPlatform = "${m.intent.arch}-linux";
          # From the repo at every deploy. The key the image takes from
          # the provider's metadata is first-boot state only: without
          # this, a new keys/<environment>.pub would change the deploy
          # address and no machine would accept it.
          users.users.root.openssh.authorizedKeys.keyFiles = keysOf m.intent;
        })
        join.machines;
    };
  };
}
