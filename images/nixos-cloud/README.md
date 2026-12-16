# images/nixos-cloud

The org's NixOS image for Hetzner Cloud. A server created from it boots
NixOS directly, and `clan machines update` then switches it in place: no
kexec, no disk wipe. User docs: `documentation/docs/nixos-cloud-image.md`.
Outputs: `flake-parts/nixos-cloud-image.nix`.

## Files

| File | What |
|---|---|
| `disk.nix` | NixOS module: partitions by label, GRUB for BIOS and UEFI, root grows. Image and machines share it |
| `metadata.nix`, `metadata.sh` | NixOS module: first-boot SSH keys, IPv6 and hostname from the metadata service |
| `image.nix` | NixOS module, image only: the `image.repart` partitions, the first-boot GRUB, the Nix database |
| `bios-boot.sh` | writes GRUB's BIOS boot code into the image file (x86) |
| `check.sh` | `packages.nixos-image-hcloud-check`: what the image holds, read without booting |
| `upload.sh` | `packages.nixos-image-hcloud-upload` |
| `fake-metadata.py` | the metadata service of `vm-tests/nixos-image-hcloud.nix` |

`nixosModules.hcloud-image` is `disk.nix` plus `metadata.nix`.

## Design choices

**systemd-repart, not make-disk-image.** nixpkgs' `image.repart` builds
the disk in a plain sandbox. `make-disk-image` runs `nixos-install` in a
VM, which needs KVM: the aarch64 builder has none, and CI has none, so
neither the ARM image nor a check in `nix flake check` could be built.

**The ARM image is put together by x86_64 tools.** The org's aarch64
builder is emulated and systemd-repart's user namespace fails there. So
repart, mkfs and zstd come from x86_64 nixpkgs; the contents (the NixOS
system, GRUB's EFI file) are aarch64, and `--architecture` is set to the
disk's so the root partition gets the ARM type.

**One layout, both firmware kinds.** GPT with a 1 MiB BIOS boot
partition, a 100 MiB ESP and the root filesystem last. Hetzner starts
cx servers with legacy BIOS and cpx, ccx and cax servers with UEFI (seen
in srvos issue 732 and Hetzner's forum; not in Hetzner's docs), and a
server keeps its snapshot when it changes type. So x86 gets GRUB twice:
BIOS code on the disk and `\EFI\BOOT\BOOTX64.EFI` on the ESP. ARM gets
`BOOTAA64.EFI` and an unused BIOS boot partition. The EFI path is the
removable one because a new server's firmware has no boot entry.

**A fixed GRUB for the first boot.** NixOS installs GRUB with
`grub-install` on the running system, which a sandbox build cannot do.
The image carries a GRUB image with a four-line script built in: search
the root label, load the image's kernel and initrd, boot. No `grub.cfg`,
no modules on disk. `bios-boot.sh` puts the BIOS half on the disk the
way `grub-bios-setup` does (`grub-bios-setup` itself refuses to run in a
sandbox). The first switch runs the normal GRUB installation from
`disk.nix` and replaces all of it; the VM test does exactly that and
reboots.

**`/boot` on the root filesystem, ESP at `/boot/efi`.** GRUB reads
kernels from `/nix/store`. The ESP holds one file and never fills up
with generations.

**`boot.growPartition` and `autoResize`.** The nixpkgs pair every cloud
image uses: growpart, then `systemd-growfs`. systemd-repart at boot would
be a second tool for the same step.

**A systemd unit, not cloud-init.** cloud-init would add Python and
about 200 MiB, run four units at every boot, write its own network
configuration next to NixOS's, and act on user data: more to break and
more to keep out of the way of the machine's real configuration. What a
first boot needs is small: read one YAML document, write
`authorized_keys`, write one networkd file. `metadata.sh` does that with
curl and yq. It only runs when the firmware says the machine is a
Hetzner server (`sys_vendor`, the test cloud-init uses), because whoever
answers on the metadata address gets root.

**Where the metadata service is.** The unit asks, in this order:

1. `fe80::a9fe:a9fe` on each network card (Hetzner's new network stack,
   hcnet; needs no address at all);
2. `169.254.169.254` over the IPv4 default route (a server with public
   IPv4);
3. `169.254.169.254` from a borrowed link-local IPv4 address (a server
   without public IPv4 on the old stack, which has no IPv4 route).

1 and 2 are what cloud-init's Hetzner datasource does today, 3 is what
its first version did. afterburn's Hetzner provider notes that servers
without public IPv4 still reach the IPv4 address link-locally.

**Network.** systemd-networkd. A catch-all network does DHCPv4 on every
network card (public and private networks). Hetzner sends no router
advertisement and no DHCPv6: the unit reads the static `/64` address,
the gateway and the DNS servers from the metadata's `network-config` and
writes them to `/run/systemd/network`, matched by MAC address. Every
setting is a default, and the catch-all sorts last, so a machine's own
network configuration wins.

**Nothing secret in the image.** The root filesystem holds `/nix/store`
and the registration file for the Nix database, nothing else: no `/etc`,
so no SSH host keys and no machine-id (both are made on first boot), no
`/root`, no user. The check asserts it.

## Tests

- `nix build .#nixos-image-hcloud-check` (by hand, and by
  `image-upload` before every upload; not in `nix flake check`, since
  CI is for checks only and this builds the whole image): builds the
  image and reads it (partition table, ESP, BIOS boot code, root
  filesystem contents, size).
- `vm-test --remote nixos-image-hcloud`: boots the x86 image under
  SeaBIOS and OVMF against a fake metadata service. Not part of
  `checks`.

Not covered by any test: a boot on Hetzner itself, and any boot of the
aarch64 image. See the docs page, "Known limits".
