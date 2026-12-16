# Hetzner Cloud for one stack: `infra.hcloud.enable = true;` creates what
# infra.fleet gives this stack among the machines and entries with
# `provider = "hcloud"`, and sets their facts, addresses, teardown
# checks and the `hcloud` CLI.
#
# Servers (machines with stack = this stack):
#   hcloud_server        labels clan, stack and the machine's `labels`
#   hcloud_firewall      `nodes` for every server (ICMP, SSH from
#                        var.admin_cidrs, firewall.extraRules, the
#                        stack's publicPorts) and one per machine with
#                        publicPorts of its own
#   hcloud_ssh_key       `admin`, from var.admin_ssh_public_key
# The site's private network (privateNetwork.enable):
#   hcloud_network       `main`, the range; hcloud_network_subnet
#                        `nodes`, its first /24, for the servers
#   hcloud_server_network  per server; Hetzner assigns the address,
#                        which is the fact privateIpv4. Hetzner's
#                        firewalls do not filter this network
# Addresses, two lifecycles (documentation/docs/terranix-design.md):
#   one lifecycle        (machine.addressStack = null) the server gets
#                        the addresses Hetzner assigns; its stack writes
#                        the facts; a destroy leaves nothing
#   split                (machine.addressStack = this stack)
#                        hcloud_primary_ip <machine>-v6 and, with ipv4,
#                        <machine>-v4: kept when the server goes, and
#                        the facts come from them. The server's stack
#                        finds them by name and writes no facts
#   hcloud_floating_ip   per floating entry; floating-ip moves it
# Outside a test stack the address objects are protected from destroy.
#
# Credentials (the stack's .env.schema): HCLOUD_TOKEN, and for a stack
# with servers TF_VAR_admin_ssh_public_key, TF_VAR_admin_cidrs
# (comma-separated).
{
  config,
  lib,
  pkgs,
  stack,
  test,
  fleet,
  infra,
  ...
}: let
  inherit (lib) mkOption types;
  cfg = config.infra.hcloud;
  everyone = ["0.0.0.0/0" "::/0"];

  mine = lib.filterAttrs (_: o: o.provider == "hcloud");
  of = infra.ofStack stack;
  servers = mine of.machines;
  addressed = mine of.addressed;
  # Addresses this stack allocates for servers of another lifecycle.
  allocated = lib.filterAttrs (_: m: m.addressStack == stack) addressed;
  # Servers that take allocated addresses (from this stack or another).
  attaching = lib.filterAttrs (_: m: m.addressStack != null) servers;
  floating = lib.filterAttrs (_: e: e.kind == "floating") (mine of.entries);

  publicPorts =
    fleet.stacks.${
      stack
    }.publicPorts or {
      tcp = [];
      udp = [];
    };
  labels = {
    clan = fleet.meta.name;
    inherit stack;
  };
  # Long-lived addresses outlive any one plan: a destroy must be meant.
  keep = lib.optionalAttrs (!test) {prevent_destroy = true;};

  ref = resource: attr: "\${${resource}.${attr}}";

  rule = protocol: port: sources: description:
    {
      direction = "in";
      inherit protocol description;
      source_ips = sources;
    }
    // lib.optionalAttrs (port != null) {inherit port;};

  publicRules = ports:
    map (port: rule "tcp" port everyone "public TCP") ports.tcp
    ++ map (port: rule "udp" port everyone "public UDP") ports.udp;

  # Machines whose own services need ports no other node opens.
  withOwnPorts = lib.filterAttrs (_: m: m.publicPorts.tcp != [] || m.publicPorts.udp != []) servers;

  # Hetzner's names for the two architectures.
  hetznerArch = {
    x86_64 = "x86";
    aarch64 = "arm";
  };
  archs = lib.unique (map (m: m.arch) (lib.attrValues servers));

  # A primary IP of a split machine: the resource when this stack
  # allocates it, else looked up by its name.
  primary = name: family:
    if allocated ? ${name}
    then "hcloud_primary_ip.${name}-${family}"
    else "data.hcloud_primary_ip.${name}-${family}";

  hcloud = "${pkgs.hcloud}/bin/hcloud";
  private = cfg.privateNetwork.enable && servers != {};
in {
  options.infra.hcloud = {
    enable = lib.mkEnableOption "Hetzner Cloud servers, addresses, firewalls and an admin SSH key for this stack's infra.fleet machines and entries";

    image = mkOption {
      type = types.str;
      default = "debian-13";
      description = "Image new servers boot when `orgImage` is off. Changes to it are no drift (ignore_changes): a running server keeps its disk.";
    };

    orgImage = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Boot the org NixOS image instead of `image`: the newest snapshot
        of the project labelled `org-image=nixos` for the machine's
        architecture (org-pkgs' nixos-image-hcloud, uploaded once per
        project). `clan machines update` then switches the machine in
        place, with no install and no disk wipe.
      '';
    };

    privateNetwork = {
      enable = lib.mkEnableOption "the site's private network: one Hetzner network for the stack, every server attached to it, each server's private address in the facts";

      range = mkOption {
        type = types.strMatching "[0-9.]+/[0-9]{1,2}";
        example = "172.20.0.0/16";
        description = "The network's IPv4 range, a /16. Outside 10.0.0.0/8 (the clusters' own ranges) and not 172.31.0.0/16 (Hetzner's gateway lives there). The servers get its first /24; the rest stays free for later subnets (elastic node groups).";
      };

      zone = mkOption {
        type = types.str;
        default = "eu-central";
        description = "The Hetzner network zone of the subnet: a site. A network cannot cross zones.";
      };
    };

    firewall.extraRules = mkOption {
      default = [];
      description = "Inbound rules every server of the stack gets, after ICMP and SSH and before the publicPorts (e.g. WireGuard ranges).";
      type = types.listOf (types.submodule {
        options = {
          protocol = mkOption {
            type = types.enum ["tcp" "udp" "icmp" "esp" "gre"];
            description = "Protocol.";
          };
          port = mkOption {
            type = types.nullOr types.str;
            default = null;
            example = "10000-29999";
            description = "Port or `a-b` range; null for icmp, esp and gre.";
          };
          sourceIps = mkOption {
            type = types.listOf types.str;
            default = everyone;
            description = "Source CIDRs (default: everyone).";
          };
          description = mkOption {
            type = types.str;
            description = "Shown in the Hetzner console.";
          };
        };
      });
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = fleet != null;
        message = "stack ${stack}: infra.hcloud needs infra.fleet (its meta.name and machines)";
      }
      {
        # A private address is assigned when the server is made, so it
        # would be a fact of a server stack, which writes none.
        assertion = cfg.privateNetwork.enable -> attaching == {};
        message = "stack ${stack}: infra.hcloud.privateNetwork works with one lifecycle only; its machines cannot set addressStack yet";
      }
    ];

    terraform.required_providers.hcloud = {
      source = "hetznercloud/hcloud";
      version = "~> 1.70";
    };

    # HCLOUD_TOKEN, read by the provider.
    provider.hcloud = {};

    data = {
      # The org image per architecture in use.
      hcloud_image = lib.mkIf cfg.orgImage (lib.listToAttrs (map (arch:
        lib.nameValuePair "nixos-${arch}" {
          with_selector = "org-image=nixos";
          with_architecture = hetznerArch.${arch};
          most_recent = true;
        })
      archs));

      # Addresses another stack allocated for this stack's servers.
      hcloud_primary_ip = lib.concatMapAttrs (name: m:
        lib.optionalAttrs (!(allocated ? ${name})) (
          {"${name}-v6".name = "${name}-v6";}
          // lib.optionalAttrs m.ipv4 {"${name}-v4".name = "${name}-v4";}
        ))
      attaching;
    };

    resource = {
      hcloud_ssh_key = lib.mkIf (servers != {}) {
        admin = {
          name = "${fleet.meta.name}-${stack}-admin";
          public_key = "\${var.admin_ssh_public_key}";
          inherit labels;
        };
      };

      hcloud_firewall = lib.mkIf (servers != {}) (
        {
          nodes = {
            name = "${fleet.meta.name}-${stack}-nodes";
            inherit labels;
            rule =
              [
                (rule "icmp" null everyone "ICMP and ICMPv6 (NDP, PMTU)")
                (rule "tcp" "22" "\${local.admin_cidrs}" "SSH from the admins")
              ]
              ++ map (r: rule r.protocol r.port r.sourceIps r.description) cfg.firewall.extraRules
              ++ publicRules publicPorts;
          };
        }
        // lib.mapAttrs (name: m: {
          name = "${fleet.meta.name}-${name}";
          inherit labels;
          rule = publicRules m.publicPorts;
        })
        withOwnPorts
      );

      hcloud_primary_ip = lib.concatMapAttrs (name: m: let
        address = family: {
          name = "${name}-${family}";
          type =
            if family == "v4"
            then "ipv4"
            else "ipv6";
          inherit (m) location;
          # The address is the point: it stays when its server goes.
          auto_delete = false;
          inherit labels;
          lifecycle = keep;
        };
      in
        {"${name}-v6" = address "v6";}
        // lib.optionalAttrs m.ipv4 {"${name}-v4" = address "v4";})
      allocated;

      hcloud_server =
        lib.mapAttrs (name: m: {
          inherit name;
          inherit (m) location;
          server_type = m.type;
          image =
            if cfg.orgImage
            then ref "data.hcloud_image.nixos-${m.arch}" "id"
            else cfg.image;
          ssh_keys = [(ref "hcloud_ssh_key.admin" "id")];
          firewall_ids =
            [(ref "hcloud_firewall.nodes" "id")]
            ++ lib.optional (withOwnPorts ? ${name}) (ref "hcloud_firewall.${name}" "id");
          public_net =
            {
              ipv4_enabled = m.ipv4;
              ipv6_enabled = true;
            }
            // lib.optionalAttrs (attaching ? ${name}) (
              {ipv6 = ref (primary name "v6") "id";}
              // lib.optionalAttrs m.ipv4 {ipv4 = ref (primary name "v4") "id";}
            );
          labels = labels // m.labels;
          lifecycle.ignore_changes = ["image" "user_data" "ssh_keys"];
        })
        servers;

      hcloud_network = lib.mkIf private {
        main = {
          name = "${fleet.meta.name}-${stack}";
          ip_range = cfg.privateNetwork.range;
          inherit labels;
        };
      };

      hcloud_network_subnet = lib.mkIf private {
        nodes = {
          network_id = ref "hcloud_network.main" "id";
          type = "cloud";
          network_zone = cfg.privateNetwork.zone;
          ip_range = "\${cidrsubnet(hcloud_network.main.ip_range, 8, 0)}";
        };
      };

      # Its own resource, not the server's `network` block: attaching
      # then never replaces a server.
      hcloud_server_network = lib.mkIf private (lib.mapAttrs (name: _: {
          server_id = ref "hcloud_server.${name}" "id";
          subnet_id = ref "hcloud_network_subnet.nodes" "id";
        })
        servers);

      hcloud_floating_ip =
        lib.mapAttrs (name: e: {
          inherit name;
          type = e.family;
          home_location = e.location;
          inherit labels;
          # floating-ip moves it at run time; tofu never assigns it.
          lifecycle = {ignore_changes = ["server_id"];} // keep;
        })
        floating;
    };

    infra = {
      admin.enable = servers != {};
      imageArchs = lib.optionals cfg.orgImage archs;

      # The expressions of every address this stack owns: a split
      # machine's from its primary IPs, the others' from their server.
      addresses =
        lib.mapAttrs (
          name: m:
            if allocated ? ${name}
            then {
              ipv4 =
                if m.ipv4
                then ref "hcloud_primary_ip.${name}-v4" "ip_address"
                else null;
              # A primary IPv6 is a /64; the server's own address is its ::1.
              ipv6 = "\${cidrhost(hcloud_primary_ip.${name}-v6.ip_network, 1)}";
            }
            else {
              ipv4 =
                if m.ipv4
                then ref "hcloud_server.${name}" "ipv4_address"
                else null;
              ipv6 = ref "hcloud_server.${name}" "ipv6_address";
            }
        )
        addressed;

      facts = {
        machines =
          lib.mapAttrs (name: m: {
            provider = "hcloud";
            inherit (m) location;
            inherit (config.infra.addresses.${name}) ipv4 ipv6;
            ipv6Prefix =
              if allocated ? ${name}
              then ref "hcloud_primary_ip.${name}-v6" "ip_network"
              else ref "hcloud_server.${name}" "ipv6_network";
            privateIpv4 =
              if private && servers ? ${name}
              then ref "hcloud_server_network.${name}" "ip"
              else null;
            gateway6 = "fe80::1";
          })
          addressed;

        entries =
          lib.mapAttrs (name: e: let
            ip = "hcloud_floating_ip.${name}";
          in {
            inherit (e) kind;
            provider = "hcloud";
            prefix =
              if e.family == "ipv6"
              then ref ip "ip_network"
              else "${ref ip "ip_address"}/32";
            holder = null;
          })
          floating;
      };

      # Every object above carries stack=<stack>. A one-lifecycle
      # server's primary IPs carry no labels and go with the server.
      teardownChecks = lib.genAttrs ["server" "firewall" "ssh-key" "floating-ip" "primary-ip" "network"] (kind: "${hcloud} ${kind} list -o noheader -l stack=${stack}");

      cli.hcloud = hcloud;
    };
  };
}
