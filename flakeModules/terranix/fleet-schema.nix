# Schema of `infra.fleet` (flakeModules.terranix): the intent, written by
# hand. Machines and entries name the stack that creates them; the
# provider modules (./providers) read them, and the join (./join.nix)
# checks them against the facts. What a provider assigns (addresses,
# ids) is not intent: that is ./facts-schema.nix.
#
# A repo adds its own fields by declaring them again, e.g. clan roles on
# every machine, and may set `labels` from them:
#   options.infra.fleet = lib.mkOption {
#     type = lib.types.submodule {
#       options.machines = lib.mkOption {
#         type = lib.types.attrsOf (lib.types.submodule ({config, ...}: {
#           options.kube = lib.mkOption { ... };
#           config.labels.kube = config.kube;
#         }));
#       };
#     };
#   };
{lib, ...}: let
  inherit (lib) mkOption types;
  name = types.strMatching "[a-z][a-z0-9-]{0,62}";

  ports = what: {
    tcp = mkOption {
      type = types.listOf types.str;
      default = [];
      example = ["80" "443"];
      description = "TCP ports (or `a-b` ranges) the provider firewall opens to everyone on ${what}.";
    };
    udp = mkOption {
      type = types.listOf types.str;
      default = [];
      example = ["3478"];
      description = "UDP ports (or ranges) the provider firewall opens to everyone on ${what}.";
    };
  };
in {
  options = {
    meta.name = mkOption {
      type = types.nullOr name;
      default = null;
      description = "The fleet's name (an infra clan's meta.name) and the `clan` label on every provider object. null: no fleet; the provider modules and the join are off.";
    };

    dns = {
      zone = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "example.org";
        description = "The zone the DNS module writes the machines' records in (records only: the zone itself is not managed).";
      };
      subdomain = mkOption {
        type = types.str;
        default = "infra";
        description = "Every name lives under <subdomain>.<zone>: <machine>.<subdomain>.<zone>.";
      };
      aliases = mkOption {
        type = types.attrsOf types.str;
        default = {};
        example = {hs = "hc-hel1-s0";};
        description = "Extra names (<name>.<subdomain>.<zone>) for a machine's addresses, e.g. a service's public name.";
      };
    };

    stacks = mkOption {
      default = {};
      description = "The stacks that hold fleet machines or entries, keyed like infra/<stack>.";
      type = types.attrsOf (types.submodule {
        options = {
          provider = mkOption {
            type = types.str;
            example = "hcloud";
            description = "The provider every machine and entry of this stack lives in (its facts must say the same).";
          };
          publicPorts = ports "every machine of the stack, beyond SSH, ICMP and the provider module's firewall.extraRules";
        };
      });
    };

    machines = mkOption {
      default = {};
      description = "Every machine, keyed by its name (also its provider server name and hostname).";
      type = types.attrsOf (types.submodule {
        options = {
          stack = mkOption {
            type = types.str;
            description = "The stack that creates this machine.";
          };
          location = mkOption {
            type = types.str;
            example = "hel1";
            description = "Provider location.";
          };
          type = mkOption {
            type = types.str;
            example = "cpx32";
            description = "Provider server type.";
          };
          ipv4 = mkOption {
            type = types.bool;
            default = false;
            description = "Whether the machine gets a public IPv4. IPv6 is always on.";
          };
          tags = mkOption {
            type = types.listOf types.str;
            default = [];
            description = "clan inventory tags.";
          };
          labels = mkOption {
            type = types.attrsOf types.str;
            default = {};
            description = "Extra provider labels on the server, on top of `clan` and `stack`.";
          };
          publicPorts = ports "this machine only (its own provider firewall), for services it serves from its own addresses";
        };
      });
    };

    entries = mkOption {
      default = {};
      description = "Public entry addresses (e.g. for edge ECMP), keyed by entry name.";
      type = types.attrsOf (types.submodule {
        options = {
          stack = mkOption {
            type = types.str;
            description = "The stack that creates this address.";
          };
          kind = mkOption {
            type = types.enum ["floating" "routed"];
            description = "floating: the provider routes it to whichever machine holds it; routed: fixed to one machine.";
          };
          family = mkOption {
            type = types.enum ["ipv4" "ipv6"];
            description = "Address family (a floating IPv6 is a /64).";
          };
          location = mkOption {
            type = types.str;
            description = "Provider home location.";
          };
        };
      });
    };
  };
}
