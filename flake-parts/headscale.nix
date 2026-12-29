# Headscale 0.30's own NixOS module, with pkgs/headscale_0_30 as its
# default package. nixpkgs' module writes keys 0.30 refuses. This one has
# every key as a typed option and runs `headscale check` on the
# configuration and the policy while the system builds. It replaces
# nixpkgs' module on a machine that imports it.
#
# The files are copies: a consumer evaluates them in a sandbox (nix-unit),
# where nothing can be fetched. checks.headscale-upstream holds them to
# the release the package builds.
{
  config,
  lib,
  ...
}: let
  upstream = ../pkgs/headscale_0_30/upstream;
in {
  flake = {
    nixosModules.headscale_0_30 = {pkgs, ...}: {
      key = "org-pkgs-headscale_0_30";
      imports = [(upstream + "/module.nix")];
      services.headscale.package = lib.mkDefault (pkgs.callPackage ../pkgs/headscale_0_30/package.nix {});
    };

    # Upstream's test kit for VM tests: a control server that clients join
    # without certificates (`hs-authkey`), and a client (`hs-join`).
    lib.headscaleTestkit = {
      server = import (upstream + "/testkit.nix") {
        nixosModules.headscale = config.flake.nixosModules.headscale_0_30;
      };
      peer = upstream + "/testkit-peer.nix";
    };
  };

  perSystem = {
    pkgs,
    self',
    ...
  }: {
    treefmt.settings.global.excludes = ["pkgs/headscale_0_30/upstream/*"];
    checks.headscale-upstream = pkgs.runCommand "headscale-upstream" {} ''
      cd ${upstream}
      for file in *.nix; do diff -u ${self'.packages.headscale_0_30.src}/nix/"$file" "$file"; done
      diff -u ${self'.packages.headscale_0_30.src}/LICENSE LICENSE
      touch $out
    '';
  };
}
