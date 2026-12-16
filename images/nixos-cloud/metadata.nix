# First-boot access on Hetzner Cloud without anything baked into the
# image: root's SSH keys, the public IPv6 address and the hostname come
# from the server's metadata service. One small unit instead of
# cloud-init; the README says why.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.hcloudImage.metadata;
in {
  options.hcloudImage.metadata.enable =
    lib.mkEnableOption ''
      root SSH keys, public IPv6 and hostname from the Hetzner Cloud
      metadata service, with DHCPv4 on every network card. A machine
      whose own configuration sets its network and its keys turns this
      off
    ''
    // {default = true;};

  config = lib.mkIf cfg.enable {
    # Everything here is a default: a machine's own network or SSH
    # settings win without mkForce.
    networking = {
      useNetworkd = lib.mkDefault true;
      useDHCP = lib.mkDefault false;
      # Unset, so the name the server was created with applies.
      hostName = lib.mkDefault "";
    };

    services = {
      # networkd hands the DNS servers to resolved.
      resolved.enable = lib.mkDefault true;
      openssh = {
        enable = lib.mkDefault true;
        settings = {
          PermitRootLogin = lib.mkDefault "prohibit-password";
          PasswordAuthentication = lib.mkDefault false;
          KbdInteractiveAuthentication = lib.mkDefault false;
        };
      };
    };

    systemd = {
      network = {
        # A server without public IPv4 never gets a DHCPv4 lease, so its
        # link never counts as online and the wait would hold up boot
        # for two minutes.
        wait-online.enable = lib.mkDefault false;
        # Sorts last: any network a machine defines itself wins. The
        # public and the private network cards both use DHCPv4; the unit
        # below adds the static IPv6 in /run/systemd/network.
        networks."99-hcloud-dhcp" = {
          matchConfig = {
            Type = "ether";
            # Real network cards only, no veth or bridge.
            Kind = "!*";
          };
          networkConfig.DHCP = "ipv4";
        };
      };

      services.hcloud-metadata = {
        description = "Root SSH keys and public IPv6 from the Hetzner Cloud metadata service";
        wantedBy = ["multi-user.target"];
        wants = ["systemd-networkd.service"];
        after = ["systemd-networkd.service"];
        # Whoever answers on the metadata address gets root: only ask
        # on Hetzner (the test cloud-init's Hetzner datasource uses).
        unitConfig.ConditionFirmware = "smbios-field(sys_vendor = Hetzner)";
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          # The script gives up after a minute; keep asking, the server
          # is unreachable until this works.
          Restart = "on-failure";
          RestartSec = 10;
          ExecStart = lib.getExe (pkgs.writeShellApplication {
            name = "hcloud-metadata";
            runtimeInputs = [pkgs.coreutils pkgs.curl pkgs.gnugrep pkgs.gnused pkgs.iproute2 pkgs.systemd pkgs.yq-go];
            text = builtins.readFile ./metadata.sh;
          });
        };
      };
    };
  };
}
