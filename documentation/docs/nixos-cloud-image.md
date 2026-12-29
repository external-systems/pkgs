# NixOS image for Hetzner Cloud

The org's own NixOS image for Hetzner Cloud servers. A server created
from it boots NixOS directly. `clan machines update` then switches it in
place: no kexec, no disk wipe, no second operating system.

Source: `images/nixos-cloud/` (its README has the design choices).

| Output | What |
|---|---|
| `packages.<system>.nixos-image-hcloud` | the image: a directory with `nixos-hcloud.raw.zst` |
| `packages.<system>.nixos-image-hcloud-upload` | uploads an image as a snapshot, prunes old ones |
| `nixosModules.hcloud-image` | the disk layout, boot loader and first-boot access, for machines made from the image |
| `nixosModules.hcloud-image-build` | any configuration as an image of its own: `config.system.build.hcloudImage` |
| `checks.<system>.nixos-image-hcloud` | reads the built image: partitions, boot code, contents |

`<system>` is `x86_64-linux` (cx, cpx, ccx servers) or `aarch64-linux`
(cax servers).

## What is in it

- A minimal NixOS from the org's nixpkgs: OpenSSH, Nix with flakes,
  `nixos-rebuild`, systemd-networkd.
- A GPT disk: BIOS boot partition, ESP (`/boot/efi`), root filesystem
  (ext4, label `nixos`). The root filesystem grows to the server's disk
  on first boot.
- GRUB for legacy BIOS and for UEFI, so one x86 image starts on every
  x86 server type. The ARM image is UEFI only.
- One unit, `hcloud-metadata.service`, that reads the server's metadata
  service at every boot:
    - root's SSH keys: the keys the server was created with, written to
      `/root/.ssh/authorized_keys` once (an existing file is kept);
    - the public IPv6 address, gateway and DNS servers, which Hetzner
      does not hand out by DHCP;
    - the hostname.
- DHCPv4 on every network card.

It works on dual-stack servers and on servers without public IPv4.

## What is not in it

The image is uploaded as a snapshot. Treat it as public.

- No SSH host keys and no machine-id: each server makes its own on first
  boot.
- No user, no password, no SSH key. Root login is by key only.
- No secret, no clan vars, no org configuration, no overlay package.
- No cloud-init: user data is ignored.

## Build

```sh
nix build .#packages.x86_64-linux.nixos-image-hcloud
nix build .#packages.aarch64-linux.nixos-image-hcloud
```

No VM and no KVM is needed; the remote builder builds the ARM image. The
result is `result/nixos-hcloud.raw.zst`, about 370 MiB (1.7 GiB
unpacked).

## Upload

Hetzner has no image upload. `hcloud-upload-image` starts a temporary
server, writes the image to its disk and takes a snapshot. That costs a
few cents and takes a few minutes.

Run it inside a stack's credentials (it needs `HCLOUD_TOKEN`; one
1Password approval):

```sh
varlock run -- nix run github:external-systems/pkgs#nixos-image-hcloud-upload -- ./result x86
varlock run -- nix run github:external-systems/pkgs#nixos-image-hcloud-upload -- ./result-arm arm
```

The last line of output is the id of the new image. Its labels:

| Label | Value |
|---|---|
| `org-image` | `nixos`, or the `--name` given |
| `arch` | `x86` or `arm` |
| `release` | the NixOS release, e.g. `27.05` (`--release`) |
| `rev` | the pkgs commit the script was built from (`--rev`; unset on a dirty tree) |

Flags after `--` go to `hcloud-upload-image upload`, e.g.
`-- --location hel1`. If an upload fails half way, remove the temporary
server with `hcloud-upload-image cleanup`.

Old images cost storage. Delete all but the newest three of one
architecture:

```sh
varlock run -- nix run github:external-systems/pkgs#nixos-image-hcloud-upload -- --prune --keep 3 x86
```

A server keeps running when its image is deleted.

## Use it in a stack

Select the newest image by label, per architecture:

In a stack of the org module, `infra.hcloud.orgImage = true;` does this for every server and architecture, and `image-upload <stack>` builds and uploads the image with the stack's token ([Terranix](terranix.md)). By hand it is:

```nix
{
  data.hcloud_image.nixos-x86 = {
    with_selector = "org-image=nixos";
    with_architecture = "x86"; # "arm" for cax servers
    most_recent = true;
  };

  resource.hcloud_server.example = {
    image = "\${data.hcloud_image.nixos-x86.id}";
    # The keys root gets on first boot.
    ssh_keys = ["\${hcloud_ssh_key.admin.id}"];
    # A newer image must not replace a running server.
    lifecycle.ignore_changes = ["image" "ssh_keys"];
  };
}
```

Create the server with at least one SSH key: without one nobody can log
in.

## Use it in a machine

The machine's clan configuration imports the same module the image is
built from. Disk layout and boot loader then match the server's disk,
and the first `clan machines update` is an ordinary switch.

```nix
# machines/<name>/configuration.nix
{inputs, ...}: {
  imports = [inputs.org-pkgs.nixosModules.hcloud-image];
}
```

- Do not add a `disko.nix` for the machine: the layout is the image's.
- `hcloudImage.metadata.enable` (default `true`) keeps the first-boot
  unit and its network defaults. A machine's own SSH keys and networkd
  networks take precedence over them.
- Set it to `false` when the machine configures its network itself
  (fixed addresses from the stack's facts, ifstate). The public IPv6
  then has to be in that configuration: nothing else sets it.
- `hcloudImage.disk` (default `/dev/sda`) is the disk GRUB's BIOS code
  goes to.

## An image of a whole configuration

For machines nobody deploys to, such as the elastic workers of
clanServices' `k3s` and `rke2`: the image is the finished machine.

```nix
packages.worker-image =
  (self.nixosConfigurations.worker.extendModules {
    modules = [
      inputs.org-pkgs.nixosModules.hcloud-image-build
      {hcloudImage.metadata.enable = false;}
    ];
  }).config.system.build.hcloudImage;
```

- `extendModules` leaves the machine's own system as it is.
- **The image is as public as its configuration.** A snapshot is readable
  by everybody with access to the project, so nothing in it may be a
  secret. An elastic worker gets its secrets from its user data.
- Upload it under its own name:
  `nixos-image-hcloud-upload --name worker-image <directory> x86`. Without
  `--name` it would get the base image's label: stacks would start
  ordinary servers from it, and `--prune` would count the two together.
- With `hcloudImage.metadata.enable = false` nothing sets the public IPv6.

## Tests

| Test | Shows |
|---|---|
| `nix build .#nixos-image-hcloud-check` (by hand, and by `image-upload` before every upload; not in CI) | GPT with the three partitions, root last; GRUB in the boot sector, the BIOS boot partition and the ESP; the root filesystem holds only `/nix/store` and the Nix registration file: no `/etc`, `/root`, `/var`; the size |
| `vm-test --remote nixos-image-hcloud` (by hand) | the x86 image boots under legacy BIOS and under UEFI; root SSH over IPv6 with a key served by a fake metadata service, on two IPv6-only networks and one dual-stack network; the root filesystem grows; host keys and machine-id differ per server; NixOS' own GRUB installation replaces the image's and the server boots again |

## Known limits

- **Not yet started on Hetzner.** Everything above ran in QEMU. A first
  server per kind (cx, cpx, cax; with and without public IPv4) is the
  missing proof: firmware kind per server type, the disk name
  `/dev/sda`, the metadata answers, the console.
- **The ARM image has never booted.** There is no KVM for aarch64 here.
  It is built and its contents are checked; its GRUB differs from the
  tested x86 one only in the target.
- **IPv6-only servers on the old network stack.** The unit reaches the
  metadata service from a link-local IPv4 address. Hetzner's tools do
  the same, but Hetzner's docs do not promise it.
- **Firmware per server type** is from reports, not from Hetzner's docs.
  The x86 image carries both, so it should not matter.
- **Private networks**: their cards get DHCPv4 from the catch-all
  network. Not tested.
- **Until the first switch** the server starts through the image's
  fixed GRUB: no boot menu, no generations.
- **The image ages.** Its nixpkgs is the one of the pkgs commit it was
  built from (label `rev`). Build and upload a new one after a nixpkgs
  update; running servers are updated by clan, not by a new image.
