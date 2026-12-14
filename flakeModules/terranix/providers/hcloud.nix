# Hetzner Cloud for one stack: `infra.hcloud.enable = true;` creates the
# infra.fleet machines and entries of this stack, plus an admin SSH key
# and its firewalls, and sets their facts, addresses, teardown checks
# and the `hcloud` CLI.
#   hcloud_server        per machine; labels clan, stack and its `labels`
#   hcloud_firewall      `nodes` for every machine (ICMP, SSH from
#                        var.admin_cidrs, firewall.extraRules, the
#                        stack's publicPorts) and one per machine with
#                        publicPorts of its own
#   hcloud_floating_ip   per floating entry; floating-ip moves it
#   hcloud_ssh_key       `admin`, from var.admin_ssh_public_key
# Credentials (the stack's .env.schema): HCLOUD_TOKEN,
# TF_VAR_admin_ssh_public_key, TF_VAR_admin_cidrs (comma-separated).
{
  config,
  lib,
  pkgs,
  stack,
  fleet,
  infra,
  ...
}: let
  inherit (lib) mkOption types;
  cfg = config.infra.hcloud;
  everyone = ["0.0.0.0/0" "::/0"];

  inherit (infra.ofStack stack) machines entries;
  floating = lib.filterAttrs (_: e: e.kind == "floating") entries;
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
  withOwnPorts = lib.filterAttrs (_: m: m.publicPorts.tcp != [] || m.publicPorts.udp != []) machines;

  hcloud = "${pkgs.hcloud}/bin/hcloud";
in {
  options.infra.hcloud = {
    enable = lib.mkEnableOption "Hetzner Cloud servers, floating IPs, firewalls and an admin SSH key for this stack's infra.fleet machines and entries";

    image = mkOption {
      type = types.str;
      default = "debian-13";
      description = "Image new servers boot. Changes to it are no drift (ignore_changes): a running server keeps its disk.";
    };

    firewall.extraRules = mkOption {
      default = [];
      description = "Inbound rules every machine of the stack gets, after ICMP and SSH and before the publicPorts (e.g. WireGuard ranges).";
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
    terraform.required_providers.hcloud = {
      source = "hetznercloud/hcloud";
      version = "~> 1.70";
    };

    assertions = [
      {
        assertion = fleet != null;
        message = "stack ${stack}: infra.hcloud needs infra.fleet (its meta.name, stacks and machines)";
      }
    ];

    # HCLOUD_TOKEN, read by the provider.
    provider.hcloud = {};

    variable = {
      admin_ssh_public_key = {
        type = "string";
        description = "The admins' SSH public key, the servers' root key (TF_VAR_admin_ssh_public_key).";
      };
      admin_cidrs = {
        type = "string";
        sensitive = true;
        description = "Comma-separated CIDRs SSH is open to (TF_VAR_admin_cidrs).";
      };
    };

    locals.admin_cidrs = "\${[for c in split(\",\", var.admin_cidrs) : trimspace(c)]}";

    resource = {
      hcloud_ssh_key.admin = {
        name = "${fleet.meta.name}-admin";
        public_key = "\${var.admin_ssh_public_key}";
        inherit labels;
      };

      hcloud_firewall =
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
        withOwnPorts;

      hcloud_server =
        lib.mapAttrs (name: m: {
          inherit name;
          inherit (m) location;
          server_type = m.type;
          inherit (cfg) image;
          ssh_keys = [(ref "hcloud_ssh_key.admin" "id")];
          firewall_ids =
            [(ref "hcloud_firewall.nodes" "id")]
            ++ lib.optional (withOwnPorts ? ${name}) (ref "hcloud_firewall.${name}" "id");
          public_net = {
            ipv4_enabled = m.ipv4;
            ipv6_enabled = true;
          };
          labels = labels // m.labels;
          lifecycle.ignore_changes = ["image" "user_data" "ssh_keys"];
        })
        machines;

      hcloud_floating_ip =
        lib.mapAttrs (name: e: {
          inherit name;
          type = e.family;
          home_location = e.location;
          inherit labels;
          # floating-ip moves it at run time; tofu never assigns it.
          lifecycle.ignore_changes = ["server_id"];
        })
        floating;
    };

    infra = {
      addresses =
        lib.mapAttrs (name: m: {
          ipv4 =
            if m.ipv4
            then ref "hcloud_server.${name}" "ipv4_address"
            else null;
          ipv6 = ref "hcloud_server.${name}" "ipv6_address";
        })
        machines;

      facts = {
        machines =
          lib.mapAttrs (name: m: let
            server = "hcloud_server.${name}";
          in {
            provider = "hcloud";
            providerId = ref server "id";
            inherit (m) location;
            ipv4 = config.infra.addresses.${name}.ipv4;
            ipv6 = ref server "ipv6_address";
            ipv6Prefix = ref server "ipv6_network";
            gateway6 = "fe80::1";
          })
          machines;

        entries =
          lib.mapAttrs (name: e: let
            ip = "hcloud_floating_ip.${name}";
          in {
            inherit (e) kind;
            provider = "hcloud";
            providerId = ref ip "id";
            prefix =
              if e.family == "ipv6"
              then ref ip "ip_network"
              else "${ref ip "ip_address"}/32";
            holder = null;
          })
          floating;
      };

      # Every object above carries stack=<stack>.
      teardownChecks = lib.genAttrs ["server" "firewall" "ssh-key" "floating-ip"] (kind: "${hcloud} ${kind} list -o noheader -l stack=${stack}");

      cli.hcloud = hcloud;
    };
  };
}
