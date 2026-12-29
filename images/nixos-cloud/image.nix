# The image itself: a GPT disk built by systemd-repart (nixpkgs'
# image.repart), which needs no VM and so builds on any builder, for
# x86_64 and aarch64 alike. Only the image imports this file; machines
# import disk.nix and metadata.nix.
{
  config,
  lib,
  modulesPath,
  pkgs,
  ...
}: let
  inherit (pkgs.stdenv.hostPlatform) isx86_64;
  inherit (config.system.build) toplevel;

  # The tools that put the disk together always run on x86_64: the
  # org's aarch64 builder is emulated, and systemd-repart's user
  # namespace does not work there. The disk's contents stay aarch64.
  tools =
    if isx86_64
    then pkgs
    else import pkgs.path {system = "x86_64-linux";};

  labelOf = mountPoint: baseNameOf config.fileSystems.${mountPoint}.device;

  efi =
    if isx86_64
    then {
      target = "x86_64-efi";
      file = "BOOTX64.EFI";
    }
    else {
      target = "arm64-efi";
      file = "BOOTAA64.EFI";
    };

  # NixOS installs GRUB from the running system (grub-install needs the
  # real disk), which an image built without a VM cannot do. So the image
  # carries a GRUB with this fixed script inside it: find the root
  # filesystem, start the one system that is in the image. The first
  # switch (`clan machines update`) runs the normal GRUB installation
  # and replaces it.
  firstBoot = pkgs.writeText "grub-first-boot.cfg" ''
    search --no-floppy --label ${labelOf "/"} --set=root
    linux ${config.boot.kernelPackages.kernel}/${config.system.boot.loader.kernelFile} init=${toplevel}/init ${toString config.boot.kernelParams}
    initrd ${config.system.build.initialRamdisk}/${config.system.boot.loader.initrdFile}
    boot
  '';
  modules = "part_gpt ext2 search search_label linux";
  loader =
    pkgs.runCommand "hcloud-first-boot-loader" {
      nativeBuildInputs = [pkgs.grub2_efi];
    } (''
        mkdir $out
        grub-mkimage --format=${efi.target} --directory=${pkgs.grub2_efi}/lib/grub/${efi.target} \
          --prefix=/boot/grub --config=${firstBoot} --output=$out/${efi.file} ${modules}
      ''
      + lib.optionalString isx86_64 ''
        grub-mkimage --format=i386-pc --directory=${pkgs.grub2}/lib/grub/i386-pc \
          --prefix=/boot/grub --config=${firstBoot} --output=$out/core.img biosdisk ${modules}
        cp ${pkgs.grub2}/lib/grub/i386-pc/boot.img $out/
      '');
in {
  imports = [
    (modulesPath + "/image/repart.nix")
    (modulesPath + "/profiles/minimal.nix")
  ];

  system.stateVersion = lib.mkDefault config.system.nixos.release;

  # `clan machines update` uploads the flake and runs nixos-rebuild on
  # the server: keep nixos-rebuild and flakes, drop the tools only an
  # installer needs.
  nix.settings.experimental-features = ["nix-command" "flakes"];
  system.tools = {
    nixos-build-vms.enable = false;
    nixos-enter.enable = false;
    nixos-generate-config.enable = false;
    nixos-install.enable = false;
    nixos-option.enable = false;
  };
  # No copy of the nixpkgs source in the image (200 MiB): nothing on the
  # server evaluates <nixpkgs> or the nixpkgs registry entry.
  nixpkgs.flake = {
    setFlakeRegistry = false;
    setNixPath = false;
  };

  # The image holds the store paths but no Nix database (there is no
  # nixos-install run). Register them on first boot, or Nix would not
  # know the running system and the first update would copy it all
  # again. Same as nixpkgs' sd-image.
  boot.postBootCommands = ''
    if [ -f /nix-path-registration ]; then
      ${lib.getExe' config.nix.package "nix-store"} --load-db </nix-path-registration \
        && rm /nix-path-registration
      touch /etc/NIXOS
      ${lib.getExe' config.nix.package "nix-env"} --profile /nix/var/nix/profiles/system --set /run/current-system
    fi
  '';

  image.repart = {
    enable = true;
    name = "nixos-hcloud";
    compression = {
      enable = true;
      # One of the formats hcloud-upload-image unpacks (bz2, xz, zstd).
      algorithm = "zstd";
      level = 19;
    };
    partitions = {
      # Where GRUB's BIOS code lives on a GPT disk. Unused on ARM, kept
      # so both architectures have one layout.
      "10-bios".repartConfig = {
        Type = "21686148-6449-6e6f-744e-656564454649";
        Label = "bios";
        SizeMinBytes = "1M";
        SizeMaxBytes = "1M";
      };
      "20-esp" = {
        contents."/EFI/BOOT/${efi.file}".source = "${loader}/${efi.file}";
        repartConfig = {
          Type = "esp";
          Format = "vfat";
          Label = labelOf "/boot/efi";
          SizeMinBytes = "100M";
          SizeMaxBytes = "100M";
        };
      };
      # Last, so it can grow into the rest of the server's disk.
      "30-root" = {
        storePaths = [toplevel];
        contents."/nix-path-registration".source = "${pkgs.closureInfo {rootPaths = [toplevel];}}/registration";
        repartConfig = {
          Type = "root";
          Format = "ext4";
          Label = labelOf "/";
          # "best" fails for ext4 in the build sandbox; "guess" leaves about
          # as much free space again, which compresses to nothing.
          Minimize = "guess";
        };
      };
    };
  };

  # repart writes partitions only. On x86, put GRUB's BIOS code on the
  # disk before the image is compressed. grub-bios-setup refuses to work
  # in a build sandbox (it looks for the device behind its own files), so
  # the script does the same three things by hand.
  system.build.hcloudImage =
    (config.system.build.image.override {
      inherit (tools) stdenvNoCC runCommand python3 ruff mypy systemd fakeroot util-linux dosfstools mtools e2fsprogs zstd;
    }).overrideAttrs (old:
      {
        # The disk's architecture, not the tools': it picks the type of
        # the root partition.
        systemdRepartFlags =
          map (flag:
            if lib.hasPrefix "--architecture=" flag
            then "--architecture=${
              if isx86_64
              then "x86-64"
              else "arm64"
            }"
            else flag)
          old.systemdRepartFlags;
      }
      // lib.optionalAttrs isx86_64 {
        postBuild = ''
          bash ${./bios-boot.sh} ${config.image.baseName}.raw ${loader}
        '';
      });
}
