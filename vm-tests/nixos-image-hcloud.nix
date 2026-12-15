# Boots the built Hetzner Cloud image (packages.nixos-image-hcloud, the
# very file that gets uploaded) three times against a fake Hetzner:
#
#   hcnet   UEFI, IPv6 only, metadata on fe80::a9fe:a9fe (new network stack)
#   legacy  BIOS, IPv6 only, metadata on 169.254.169.254, no DHCP
#   dual    BIOS, DHCPv4 and IPv6, metadata on 169.254.169.254
#
# Each server gets root's SSH key from the metadata service (the key is
# made when the test runs, so it cannot be in the image), is reached
# over its public IPv6 through the gateway fe80::1, and has grown its
# root filesystem to the disk. hcnet and legacy then install GRUB the
# NixOS way, as the first `clan machines update` does, and boot again.
#
# x86_64 only: there is no KVM for aarch64 here. Run: vm-test --remote
# nixos-image-hcloud
{
  self,
  pkgs,
  config,
  ...
}: let
  image = self.packages.${pkgs.stdenv.hostPlatform.system}.nixos-image-hcloud;
  disk = pkgs.runCommand "nixos-hcloud.raw" {nativeBuildInputs = [pkgs.zstd];} ''
    zstd --decompress ${image}/nixos-hcloud.raw.zst -o $out
  '';
  qemu = config.qemu.package;
  # As on Hetzner: the disk on virtio-scsi (/dev/sda), one virtio
  # network card, "Hetzner" as the system manufacturer.
  # {disk} is filled in by the test script.
  start = vlan: firmware:
    toString ([
        "${qemu}/bin/qemu-kvm -m 1024 -smp 2"
        "-smbios type=1,manufacturer=Hetzner"
        "-device virtio-scsi-pci"
        "-drive file={disk},if=none,id=root,format=qcow2"
        "-device scsi-hd,drive=root"
        "-netdev vde,id=net,sock=$QEMU_VDE_SOCKET_${toString vlan}"
        "-device virtio-net-pci,netdev=net,mac=52:54:00:a0:00:0${toString vlan}"
      ]
      ++ firmware);
  uefi = ["-bios ${pkgs.OVMF.fd}/FV/OVMF.fd"];
in {
  nodes.hetzner = {pkgs, ...}: {
    virtualisation.vlans = [1 2 3];
    networking.firewall.enable = false;
    environment.systemPackages = [pkgs.python3];
    # Only the dual-stack network has DHCP.
    services.dnsmasq = {
      enable = true;
      settings = {
        port = 0;
        interface = "eth3";
        bind-interfaces = true;
        dhcp-range = "192.0.2.10,192.0.2.10,1h";
        dhcp-option = "option:router,192.0.2.1";
      };
    };
  };

  testScript = ''
    import os
    import shlex
    import subprocess

    tmp = os.environ["TMPDIR"]
    ssh = (
        "ssh -i /root/key -b 2001:db8:ffff::1 -o BatchMode=yes -o ConnectTimeout=5"
        " -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
    )
    fake = "${../images/nixos-cloud/fake-metadata.py}"

    # name: (vlan, address the fake metadata service listens on)
    servers = {
        "hcnet": (1, "fe80::a9fe:a9fe"),
        "legacy": (2, "169.254.169.254"),
        "dual": (3, "169.254.169.254"),
    }


    def address(name):
        return f"2001:db8:a{servers[name][0]}::1"


    def run(name, command):
        return hetzner.succeed(f"{ssh} root@{address(name)} {shlex.quote(command)}").strip()


    def up(name):
        hetzner.wait_until_succeeds(f"{ssh} root@{address(name)} true", timeout=300)


    hetzner.start()
    hetzner.wait_for_unit("multi-user.target")
    hetzner.succeed("ssh-keygen -q -t ed25519 -N ''' -f /root/key")
    key = hetzner.succeed("cat /root/key.pub").strip()

    with subtest("the fake Hetzner: gateway fe80::1 and a metadata service per network"):
        # The client's address is outside every server's /64: answers
        # must come back through the server's default route.
        hetzner.succeed("ip address add 2001:db8:ffff::1/128 dev lo")
        hetzner.succeed("ip address add 169.254.169.254/16 dev eth2")
        hetzner.succeed("ip address add 192.0.2.1/24 dev eth3")
        hetzner.succeed("ip address add fe80::a9fe:a9fe/64 dev eth1 nodad")
        for name, (vlan, listen) in servers.items():
            card = f"eth{vlan}"
            hetzner.succeed(f"ip address add fe80::1/64 dev {card} nodad")
            hetzner.succeed(f"ip -6 route add 2001:db8:a{vlan}::/64 dev {card}")
            hetzner.succeed(f"""cat > /root/{name}.yaml <<'END'
    hostname: image-{name}
    instance-id: 4242{vlan}
    public-keys:
    - {key}
    network-config:
      version: 1
      config:
      - type: physical
        name: eth0
        mac_address: 52:54:00:a0:00:0{vlan}
        subnets:
        - ipv4: true
          type: dhcp
        - ipv6: true
          type: static
          address: 2001:db8:a{vlan}::1/64
          gateway: fe80::1
          dns_nameservers:
          - 2001:db8:ffff::53
    END""")
            hetzner.succeed(
                f"systemd-run --unit=metadata-{name} python3 {fake} {listen} {card} /root/{name}.yaml"
            )
        hetzner.systemctl("restart dnsmasq.service")

    images = {}
    for name, command in {
        "hcnet": "${start 1 uefi}",
        "legacy": "${start 2 []}",
        "dual": "${start 3 []}",
    }.items():
        # The image stays read-only; each server gets a 20 GiB disk on it.
        subprocess.run(
            ["${qemu}/bin/qemu-img", "create", "-q", "-f", "qcow2", "-F", "raw",
             "-b", "${disk}", f"{tmp}/{name}.qcow2", "20G"],
            check=True,
        )
        images[name] = create_machine(command.format(disk=f"{tmp}/{name}.qcow2"), name=name)
        images[name].start(allow_reboot=True)

    # The driver only stops the machines it knows: stop the image's
    # servers ourselves, or a failed assertion waits for the timeout.
    try:
        for name in servers:
            with subtest(f"{name}: root SSH over IPv6 with the key from the metadata service"):
                up(name)
                assert run(name, "cat /proc/sys/kernel/hostname") == f"image-{name}"
                assert key in run(name, "cat /root/.ssh/authorized_keys")
                # The first try that answers, per network kind.
                log = run(name, "journalctl --no-pager --unit hcloud-metadata")
                expected = {
                    "hcnet": "metadata from fe80::a9fe:a9fe on",
                    "legacy": "metadata from 169.254.169.254 on",
                    "dual": "metadata from 169.254.169.254\n",
                }[name]
                assert expected in log + "\n", log

            with subtest(f"{name}: network"):
                ipv4 = run(name, "ip -4 -oneline address show scope global")
                if name == "dual":
                    assert "192.0.2.10" in ipv4, ipv4
                else:
                    assert ipv4 == "", ipv4
                assert "2001:db8:ffff::53" in run(name, "resolvectl dns")

            with subtest(f"{name}: firmware, disk and Nix database"):
                firmware = run(name, "test -d /sys/firmware/efi && echo uefi || echo bios")
                assert firmware == ("uefi" if name == "hcnet" else "bios"), firmware
                assert run(name, "readlink --canonicalize /dev/disk/by-label/nixos") == "/dev/sda3"
                # 20 GiB disk, 1.6 GiB image.
                size = int(run(name, "df --output=size --block-size=1G / | tail -n 1"))
                assert size >= 18, f"root filesystem is {size} GiB"
                run(name, "test ! -e /nix-path-registration")
                run(name, "nix-store --query --requisites /run/current-system > /dev/null")
                run(name, "test $(readlink --canonicalize /nix/var/nix/profiles/system) = $(readlink --canonicalize /run/current-system)")

        with subtest("host keys and machine-id are made on first boot, per server"):
            for path in ("/etc/ssh/ssh_host_ed25519_key.pub", "/etc/machine-id"):
                values = {run(name, f"cat {path}") for name in servers}
                assert len(values) == len(servers), f"{path} is the same on two servers"

        for name in ("hcnet", "legacy"):
            with subtest(f"{name}: GRUB installed by NixOS replaces the image's and boots"):
                run(name, "test ! -e /boot/grub/grub.cfg")
                run(name, "NIXOS_INSTALL_BOOTLOADER=1 /run/current-system/bin/switch-to-configuration boot")
                run(name, "grep 'NixOS' /boot/grub/grub.cfg > /dev/null")
                before = run(name, "cat /proc/sys/kernel/random/boot_id")
                hetzner.execute(f"{ssh} root@{address(name)} systemctl reboot")
                # A new boot id; no answer while it restarts is not one.
                hetzner.wait_until_succeeds(
                    f"{ssh} root@{address(name)} cat /proc/sys/kernel/random/boot_id | grep -v -x {before} | grep -x '[0-9a-f-]*' >/dev/null",
                    timeout=300,
                )
                assert key in run(name, "cat /root/.ssh/authorized_keys")
                # Through grub.cfg this time: it names the disk, the image's
                # GRUB searches the label.
                cmdline = run(name, "cat /proc/cmdline")
                assert "BOOT_IMAGE=(" in cmdline, cmdline
    finally:
        for machine in images.values():
            machine.crash()
  '';
}
