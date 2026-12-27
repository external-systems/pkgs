# Hetzner Cloud for one stack: `infra.hcloud.enable = true;` creates what
# infra.fleet gives this stack among the machines and entries with
# `provider = "hcloud"`, and sets their facts, addresses, teardown
# checks and the `hcloud` CLI.
#
# Servers (machines with stack = this stack):
#   hcloud_server        labels clan, stack, machine, fw-<name> per named
#                        firewall it joins, and the machine's `labels`
#   hcloud_firewall      all attached by label selector, so a firewall
#                        exists before the servers it guards: `nodes`
#                        for every server (ICMP, SSH from
#                        var.admin_cidrs, firewall.extraRules, the
#                        stack's publicPorts), one per named firewall of
#                        the stack (fleet stacks.<stack>.firewalls; the
#                        machines that list it) and one per machine
#                        with publicPorts of its own
#   hcloud_ssh_key       `admin`, the repo's infra.adminKeys file (else
#                        var.admin_ssh_public_key)
#   hcloud_placement_group  `main`, spread (placementGroup.enable)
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
#   own                  (machine.addressStack = machine.stack) both in
#                        one stack: the primary IPs are their own
#                        objects, so a resize or a new server keeps them
#   hcloud_floating_ip   per floating entry; floating-ip moves it
# Outside a test stack the address objects are protected from destroy
# twice: prevent_destroy (while the object is in the fleet) and
# Hetzner's delete protection (also once it is taken out of the fleet,
# when its prevent_destroy is gone with it).
# deleteProtection.enable protects everything else that can be the same
# way. deleteProtection.except names the objects about to be removed.
#
# Storage boxes (fleet storageBoxes with stack = this stack):
#   hcloud_storage_box   access settings and snapshot plan from the
#                        fleet; its server and username are facts
#   hcloud_storage_box_subaccount  `<box>-<sub>` per sub-account
#
# Credentials (the stack's .env.schema): HCLOUD_TOKEN, for a stack
# with servers TF_VAR_admin_cidrs (and TF_VAR_admin_ssh_public_key in a
# repo without infra.adminKeys)
# (comma-separated), and per storage box TF_VAR_storage_box_<box>_password
# and TF_VAR_storage_box_<box>_<sub>_password (`-` in names becomes `_`).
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
  boxes = mine of.storageBoxes;
  # Servers that attach addresses another stack allocated.
  foreign = lib.filterAttrs (_: m: m.addressStack != stack) attaching;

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
  # Selects this stack's servers (and more labels narrow it further).
  selector = extra: lib.concatStringsSep "," (lib.mapAttrsToList (k: v: "${k}=${v}") (labels // extra));
  # Named in deleteProtection.except: about to be removed.
  open = name: lib.elem name cfg.deleteProtection.except;
  # Long-lived addresses outlive any one plan: a destroy must be meant.
  # prevent_destroy goes away with the resource, so it only guards an
  # object that is still in the fleet; Hetzner's delete protection also
  # refuses once it was taken out.
  keep = name: lib.optionalAttrs (!test && !open name) {prevent_destroy = true;};
  addressProtection = name: lib.optionalAttrs (!test && !open name) {delete_protection = true;};
  protect = cfg.deleteProtection.enable;
  protected = name: protect && !open name;
  # Every other object that has Hetzner's delete protection.
  protection = name: lib.optionalAttrs (protected name) {delete_protection = true;};
  # Labels the module sets itself: the firewalls select servers by them.
  reserved = label: lib.elem label ["clan" "stack" "machine"] || lib.hasPrefix "fw-" label;
  # The address Hetzner gave a server on the private network, kept: a
  # server made again takes it back.
  privateOf = name: infra.machines.${name}.facts.privateIpv4 or null;
  # The stack's named firewalls (fleet stacks.<stack>.firewalls).
  groups = fleet.stacks.${stack}.firewalls or {};
  groupLabel = group: "fw-${group}";
  # A storage box password variable: never in Nix, only from the stack's
  # credentials.
  passwordVar = parts: "storage_box_${lib.replaceStrings ["-"] ["_"] (lib.concatStringsSep "_" parts)}_password";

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

    placementGroup.enable = lib.mkEnableOption "one spread placement group for the stack's servers: each runs on another physical host (at most 10 servers)";

    deleteProtection = {
      enable = lib.mkEnableOption ''
        Hetzner's delete protection (rebuild protection on servers) on every
        object of the stack that has it, and prevent_destroy on servers and
        storage boxes too. Removing something then takes two changes: name
        it in `except` and apply, then remove it. Never in a test stack
      '';

      except = mkOption {
        type = types.listOf types.str;
        default = [];
        example = ["web4"];
        description = ''
          Machines, entries and storage boxes of this stack (by fleet
          name) that are about to be removed: their objects lose both
          protections, also the address objects every non-test stack
          protects. Everything else stays protected. A name that is not
          in the fleet fails the stack, so the list is emptied by the
          change that removes the object.
        '';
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
    assertions =
      [
        {
          assertion = fleet != null;
          message = "stack ${stack}: infra.hcloud needs infra.fleet (its meta.name and machines)";
        }
        {
          # A private address is assigned when the server is made, so it
          # would be a fact of a server stack, which writes none.
          # Own addresses (addressStack = this stack) are fine.
          assertion = cfg.privateNetwork.enable -> foreign == {};
          message = "stack ${stack}: infra.hcloud.privateNetwork needs the servers' addresses in the same stack; ${toString (lib.attrNames foreign)} take theirs from another stack";
        }
        {
          assertion = !(protect && test);
          message = "stack ${stack}: a test stack is destroyed whole, so infra.hcloud.deleteProtection must stay off";
        }
        {
          assertion = cfg.placementGroup.enable -> lib.length (lib.attrNames servers) <= 10;
          message = "stack ${stack}: a Hetzner spread placement group holds at most 10 servers";
        }
        {
          # The servers' subnet is the range's first /24, cut as 8 more bits.
          assertion = cfg.privateNetwork.enable -> lib.hasSuffix "/16" cfg.privateNetwork.range;
          message = "stack ${stack}: infra.hcloud.privateNetwork.range must be a /16, got ${cfg.privateNetwork.range}";
        }
        {
          assertion = lib.all (name: servers ? ${name} || addressed ? ${name} || floating ? ${name} || boxes ? ${name}) cfg.deleteProtection.except;
          message = "stack ${stack}: infra.hcloud.deleteProtection.except names ${toString (lib.filter (name: !(servers ? ${name} || addressed ? ${name} || floating ? ${name} || boxes ? ${name})) cfg.deleteProtection.except)}, which this stack does not hold";
        }
      ]
      ++ lib.mapAttrsToList (name: m: {
        # A machine label that replaces one of these takes the server
        # out of the firewalls that select it.
        assertion = !lib.any reserved (lib.attrNames m.labels);
        message = "machine ${name}: labels ${toString (lib.filter reserved (lib.attrNames m.labels))} are set by infra.hcloud (clan, stack, machine, fw-*); name them differently";
      })
      servers
      ++ lib.mapAttrsToList (name: m: {
        assertion = lib.all (g: groups ? ${g}) m.firewalls;
        message = "machine ${name}: firewalls ${toString (lib.filter (g: !(groups ? ${g})) m.firewalls)} not in infra.fleet stacks.${stack}.firewalls";
      })
      servers;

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
      hcloud_primary_ip =
        lib.concatMapAttrs (name: m:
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
          public_key = "\${local.admin_ssh_public_key}";
          inherit labels;
        };
      };

      hcloud_firewall = lib.mkIf (servers != {}) (
        {
          nodes = {
            name = "${fleet.meta.name}-${stack}-nodes";
            inherit labels;
            apply_to = [{label_selector = selector {};}];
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
          apply_to = [{label_selector = selector {machine = name;};}];
          rule = publicRules m.publicPorts;
        })
        withOwnPorts
        // lib.mapAttrs' (group: ports:
          lib.nameValuePair "group-${group}" {
            name = "${fleet.meta.name}-${stack}-${group}";
            inherit labels;
            apply_to = [{label_selector = selector {${groupLabel group} = "true";};}];
            rule = publicRules ports;
          })
        groups
      );

      hcloud_placement_group = lib.mkIf (cfg.placementGroup.enable && servers != {}) {
        main = {
          name = "${fleet.meta.name}-${stack}";
          type = "spread";
          inherit labels;
        };
      };

      hcloud_primary_ip =
        lib.concatMapAttrs (name: m: let
          address = family:
            {
              name = "${name}-${family}";
              type =
                if family == "v4"
                then "ipv4"
                else "ipv6";
              inherit (m) location;
              # The address is the point: it stays when its server goes.
              auto_delete = false;
              inherit labels;
              lifecycle = keep name;
            }
            // addressProtection name;
        in
          {"${name}-v6" = address "v6";}
          // lib.optionalAttrs m.ipv4 {"${name}-v4" = address "v4";})
        allocated;

      hcloud_server =
        lib.mapAttrs (name: m:
          {
            inherit name;
            inherit (m) location;
            server_type = m.type;
            image =
              if cfg.orgImage
              then ref "data.hcloud_image.nixos-${m.arch}" "id"
              else cfg.image;
            ssh_keys = [(ref "hcloud_ssh_key.admin" "id")];
            # The firewalls select the server by its labels; they must
            # exist before it boots.
            depends_on =
              ["hcloud_firewall.nodes"]
              ++ lib.optional (withOwnPorts ? ${name}) "hcloud_firewall.${name}"
              ++ map (g: "hcloud_firewall.group-${g}") m.firewalls;
            public_net =
              {
                ipv4_enabled = m.ipv4;
                ipv6_enabled = true;
              }
              // lib.optionalAttrs (attaching ? ${name}) (
                {ipv6 = ref (primary name "v6") "id";}
                // lib.optionalAttrs m.ipv4 {ipv4 = ref (primary name "v4") "id";}
              );
            labels =
              labels
              // {machine = name;}
              // lib.listToAttrs (map (g: lib.nameValuePair (groupLabel g) "true") m.firewalls)
              // m.labels;
            lifecycle = {ignore_changes = ["image" "user_data" "ssh_keys"];} // lib.optionalAttrs (protected name) (keep name);
          }
          // lib.optionalAttrs cfg.placementGroup.enable {placement_group_id = ref "hcloud_placement_group.main" "id";}
          // lib.optionalAttrs (protected name) {
            delete_protection = true;
            # Hetzner wants both protections equal on a server.
            rebuild_protection = true;
          })
        servers;

      hcloud_network = lib.mkIf private {
        main =
          {
            name = "${fleet.meta.name}-${stack}";
            ip_range = cfg.privateNetwork.range;
            inherit labels;
          }
          // lib.optionalAttrs protect {delete_protection = true;};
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
      hcloud_server_network = lib.mkIf private (lib.mapAttrs (name: _:
          {
            server_id = ref "hcloud_server.${name}" "id";
            subnet_id = ref "hcloud_network_subnet.nodes" "id";
          }
          # Hetzner picks the address the first time; from then on the
          # committed fact pins it.
          // lib.optionalAttrs (privateOf name != null) {ip = privateOf name;})
        servers);

      hcloud_floating_ip =
        lib.mapAttrs (name: e:
          {
            inherit name;
            type = e.family;
            home_location = e.location;
            inherit labels;
            # floating-ip moves it at run time; tofu never assigns it.
            lifecycle = {ignore_changes = ["server_id"];} // keep name;
          }
          // addressProtection name)
        floating;

      hcloud_storage_box =
        lib.mapAttrs (name: b:
          {
            inherit name labels;
            inherit (b) location;
            storage_box_type = b.type;
            password = "\${var.${passwordVar [name]}}";
            access_settings = {
              ssh_enabled = b.access.ssh;
              samba_enabled = b.access.samba;
              webdav_enabled = b.access.webdav;
              reachable_externally = b.access.external;
            };
            # The data is the point: it outlives any plan. SSH keys are
            # never set here (a change would replace the box): they go
            # into the box's .ssh/authorized_keys.
            lifecycle = keep name;
          }
          // lib.optionalAttrs (b.snapshotPlan != null) {
            snapshot_plan = {
              inherit (b.snapshotPlan) hour minute;
              max_snapshots = b.snapshotPlan.maxSnapshots;
            };
          }
          // protection name)
        boxes;

      hcloud_storage_box_subaccount =
        lib.concatMapAttrs (box: b:
          lib.mapAttrs' (sub: a:
            lib.nameValuePair "${box}-${sub}" {
              name = sub;
              storage_box_id = ref "hcloud_storage_box.${box}" "id";
              home_directory = a.homeDirectory;
              password = "\${var.${passwordVar [box sub]}}";
              access_settings = {
                ssh_enabled = a.ssh;
                samba_enabled = a.samba;
                webdav_enabled = a.webdav;
                reachable_externally = a.external;
                inherit (a) readonly;
              };
              inherit labels;
            })
          b.subaccounts)
        boxes;
    };

    variable =
      lib.concatMapAttrs (box: b:
        {
          ${passwordVar [box]} = {
            type = "string";
            sensitive = true;
            description = "Password of the storage box ${box} (TF_VAR_${passwordVar [box]}).";
          };
        }
        // lib.mapAttrs' (sub: _:
          lib.nameValuePair (passwordVar [box sub]) {
            type = "string";
            sensitive = true;
            description = "Password of the sub-account ${sub} of the storage box ${box} (TF_VAR_${passwordVar [box sub]}).";
          })
        b.subaccounts)
      boxes;

    infra = {
      admin.enable = servers != {};
      imageArchs = lib.optionals cfg.orgImage archs;
      env = ["HCLOUD_TOKEN"];
      claimed = {
        machines = lib.attrNames servers;
        addressed = lib.attrNames addressed;
        entries = lib.attrNames floating;
        storageBoxes = lib.attrNames boxes;
      };
      # A new server type powers the server off for the resize: one
      # machine per apply, or a cluster loses its quorum.
      serial = lib.optionalAttrs (!test) {hcloud_server = ["server_type"];};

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
            # a resize keeps it, a new server has a new one
            serverId =
              if servers ? ${name}
              then ref "hcloud_server.${name}" "id"
              else null;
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

        storageBoxes =
          lib.mapAttrs (name: b: let
            box = "hcloud_storage_box.${name}";
          in {
            provider = "hcloud";
            inherit (b) location;
            server = ref box "server";
            username = ref box "username";
            subaccounts =
              lib.mapAttrs (sub: _: let
                account = "hcloud_storage_box_subaccount.${name}-${sub}";
              in {
                server = ref account "server";
                username = ref account "username";
              })
              b.subaccounts;
          })
          boxes;
      };

      # Every object above carries stack=<stack>. A one-lifecycle
      # server's primary IPs carry no labels and go with the server.
      teardownChecks = lib.genAttrs ["server" "firewall" "ssh-key" "floating-ip" "primary-ip" "network" "placement-group" "storage-box"] (kind: "${hcloud} ${kind} list -o noheader -l stack=${stack}");

      cli.hcloud = hcloud;
    };
  };
}
