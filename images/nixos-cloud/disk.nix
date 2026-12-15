# Disk layout and boot settings of the org's Hetzner Cloud image. The
# image and every machine created from it import this one module, so a
# later `clan machines update` finds the partitions and the boot loader
# it expects and switches in place.
{
  config,
  lib,
  modulesPath,
  pkgs,
  ...
}: let
  inherit (pkgs.stdenv.hostPlatform) isx86_64;
in {
  # virtio disk, network and console drivers in the initrd.
  imports = [(modulesPath + "/profiles/qemu-guest.nix")];

  options.hcloudImage.disk = lib.mkOption {
    type = lib.types.str;
    default = "/dev/sda";
    description = ''
      The server's root disk, where GRUB's BIOS boot code goes on x86.
      Hetzner Cloud attaches it as the first virtio-scsi disk; volumes
      come after it.
    '';
  };

  config = {
    # By label, as the image builder writes them (image.nix reads the
    # labels from here): the same on every server and both architectures.
    fileSystems = {
      "/" = {
        device = "/dev/disk/by-label/nixos";
        fsType = "ext4";
        # The image is as small as its contents; the server's disk is not.
        autoResize = true;
      };
      # /boot stays on the root filesystem and GRUB reads kernels from
      # /nix/store, so the ESP only holds GRUB itself and stays small.
      "/boot/efi" = {
        device = "/dev/disk/by-label/ESP";
        fsType = "vfat";
        options = ["umask=0077"];
      };
    };

    boot = {
      growPartition = true;

      loader = {
        grub = {
          enable = true;
          # Hetzner boots cx types with legacy BIOS and cpx, ccx and cax
          # types with UEFI, and one snapshot must start on all of them:
          # GRUB goes to the disk's BIOS boot partition (x86) and to the
          # ESP.
          device =
            if isx86_64
            then config.hcloudImage.disk
            else "nodev";
          efiSupport = true;
          # A server made from a snapshot has no boot entry in its
          # firmware: only the fallback path \EFI\BOOT\BOOT<arch>.EFI is
          # found.
          efiInstallAsRemovable = true;
        };
        efi.efiSysMountPoint = "/boot/efi";
      };

      # The console in the Hetzner web UI is the VGA one (tty0, last so
      # it is /dev/console); x86 also logs to the serial port.
      kernelParams = lib.optional isx86_64 "console=ttyS0,115200" ++ ["console=tty0"];
      # cax servers show nothing on the console without it.
      initrd.kernelModules = lib.optional (!isx86_64) "virtio_gpu";
    };
  };
}
