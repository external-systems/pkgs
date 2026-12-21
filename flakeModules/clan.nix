# What every clan repo (home, the infra clans) shares on the flake side:
#   packages.clan-cli         the repo's own clan-core pin (its input
#                             `clan-core`), with the org nix; the devenv
#                             module org-pkgs/devenv/clan builds it for
#                             the `clan` script
#   checks.machine-<name>     every machine's system (org.clan.machineChecks):
#                             CI proves each builds before a merge
# Import next to inputs.clan-core.flakeModules.default.
{
  config,
  lib,
  self,
  ...
}: {
  options.org.clan.machineChecks = lib.mkEnableOption "checks.machine-<name>: every machine's system built by `nix flake check`. Right for a few small servers (an infra clan); a fleet of desktops builds a lot";

  config.perSystem = {
    inputs',
    pkgs,
    system,
    ...
  }: {
    # clan-core pins a nix for its own CI timing that the org nixpkgs
    # may have removed: use the default nix instead.
    packages.clan-cli =
      (inputs'.clan-core.packages.clan-cli.override {inherit (pkgs) nix;}).overrideAttrs
      (old: {
        # Structured attributes keep list items apart, so split
        # clan-core's combined --unset arguments for makeWrapper.
        makeWrapperArgs =
          lib.concatMap (
            arg:
              if lib.hasPrefix "--unset " arg
              then lib.splitString " " arg
              else [arg]
          )
          old.makeWrapperArgs;
      });

    checks = lib.mkIf config.org.clan.machineChecks (
      lib.mapAttrs' (name: machine: lib.nameValuePair "machine-${name}" machine.config.system.build.toplevel)
      (lib.filterAttrs (_: machine: machine.pkgs.stdenv.hostPlatform.system == system) (self.nixosConfigurations or {}))
    );
  };
}
