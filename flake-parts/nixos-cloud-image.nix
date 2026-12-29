# The org's NixOS image for Hetzner Cloud (images/nixos-cloud): the
# image and its upload script as packages, the NixOS module that
# machines made from the image import, and the check of what the image
# holds (a package, built by hand and before an upload). The boot test is vm-tests/nixos-image-hcloud.nix.
{
  inputs,
  lib,
  self,
  ...
}: let
  dir = ../images/nixos-cloud;
  modules = [(dir + "/disk.nix") (dir + "/metadata.nix")];
in {
  flake.nixosModules = {
    hcloud-image.imports = modules;
    # Any configuration as an image of its own (an elastic worker, which
    # nobody deploys to): `config.system.build.hcloudImage`. Give it with
    # `extendModules`, so the machine's own system stays as it is.
    hcloud-image-build.imports = modules ++ [(dir + "/image.nix")];
    # A clan machine on Hetzner Cloud that booted the org image: the
    # image's own module (its disk, boot loader and metadata, so the
    # system switches the running disk; never a disko layout) and flakes.
    # clanServices.flakeModules.infra-clan gives it to every hcloud machine.
    hcloud-machine = {
      imports = modules;
      nix.settings.experimental-features = ["nix-command" "flakes"];
    };
  };

  perSystem = {
    pkgs,
    system,
    ...
  }: let
    # Plain nixpkgs, no org overlay: the image is the smallest NixOS
    # that a machine's own configuration then replaces.
    nixos = inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      modules = [self.nixosModules.hcloud-image-build];
    };
    inherit (nixos) config;
    image = config.system.build.hcloudImage;
    inherit (pkgs.stdenv.hostPlatform) isx86_64;
  in {
    packages = {
      # A directory with the compressed raw disk (nixos-hcloud.raw.zst)
      # and repart's partition report.
      nixos-image-hcloud = image;

      nixos-image-hcloud-upload = pkgs.writeShellApplication {
        name = "nixos-image-hcloud-upload";
        runtimeInputs = [pkgs.coreutils pkgs.findutils pkgs.hcloud pkgs.hcloud-upload-image];
        # The labels' defaults. Only the script changes with every
        # commit, never the image.
        text = ''
          defaultRelease=${lib.escapeShellArg config.system.nixos.release}
          defaultRev=${lib.escapeShellArg (self.shortRev or "")}
          ${builtins.readFile (dir + "/upload.sh")}
        '';
      };

      # What the image holds, read with sfdisk, mtools and debugfs: no
      # VM. A package, not a check: it builds the whole image, and CI
      # is for checks only. `image-upload` builds it before an upload.
      nixos-image-hcloud-check =
        pkgs.runCommand "nixos-image-hcloud-check" {
          nativeBuildInputs = [pkgs.zstd pkgs.util-linux pkgs.jq pkgs.mtools pkgs.e2fsprogs];
          image = "${image}/${config.image.filePath}";
          efiFile =
            if isx86_64
            then "BOOTX64.EFI"
            else "BOOTAA64.EFI";
          rootType =
            if isx86_64
            then "4F68BCE3-E8CD-4DB1-96E7-FBCAF984B709"
            else "B921B045-1DF0-41C3-AF44-4C6F280D3FAE";
          bios = lib.boolToString isx86_64;
          # 1 GiB: a jump past it means something large got into the image.
          maxBytes = 1024 * 1024 * 1024;
          # The root filesystem grows on first boot (shown by the VM test).
          grows = assert config.boot.growPartition && config.fileSystems."/".autoResize; "yes";
        } ''
          set -euo pipefail
          ${builtins.readFile (dir + "/check.sh")}
        '';
    };
  };
}
