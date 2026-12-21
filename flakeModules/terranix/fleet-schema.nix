# Schema of `infra.fleet` (flakeModules.terranix): the intent, written by
# hand. Machines and entries name their provider and the stack that
# creates them; the provider modules (./providers) read them, and the
# join (./join.nix) checks them against the facts. What a provider
# assigns (addresses) is not intent: that is ./facts-schema.nix.
#
# Two lifecycles (documentation/docs/terranix-design.md): a machine with
# `addressStack` gets its public addresses from that stack, allocated
# once, and its server from `stack`, rebuilt at will with no new facts.
# Without it (test stacks) the server's stack owns both and a destroy
# leaves nothing. A machine whose `addressStack` is its own `stack` keeps
# both in one stack: the primary IPs are still objects of their own, so
# a server can be resized or replaced and keep its addresses.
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

  # How a storage box account is reached. Off by default: a box is
  # opened per protocol, and only inside the provider's network.
  access = who: {
    ssh = mkOption {
      type = types.bool;
      default = false;
      description = "SSH (SFTP, rsync, borg, restic) for ${who}.";
    };
    samba = mkOption {
      type = types.bool;
      default = false;
      description = "SMB/CIFS for ${who}.";
    };
    webdav = mkOption {
      type = types.bool;
      default = false;
      description = "WebDAV for ${who}.";
    };
    external = mkOption {
      type = types.bool;
      default = false;
      description = "Whether ${who} is reachable from outside the provider's network.";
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
      description = "Per-stack intent, keyed like infra/<stack>. A stack that only needs the defaults needs no entry.";
      type = types.attrsOf (types.submodule {
        options = {
          publicPorts = ports "every machine of the stack, beyond SSH, ICMP and the provider module's firewall.extraRules";
          firewalls = mkOption {
            default = {};
            example = {
              web = {
                tcp = ["80" "443"];
                udp = ["443"];
              };
            };
            description = "Named firewalls of the stack, each a set of ports open to everyone. A machine joins one by listing its name in `firewalls`; the provider attaches it by label, so a new machine that lists it gets it too.";
            type = types.attrsOf (types.submodule {options = ports "every machine that lists this firewall";});
          };
        };
      });
    };

    machines = mkOption {
      default = {};
      description = "Every machine, keyed by its name (also its provider server name and hostname).";
      type = types.attrsOf (types.submodule {
        options = {
          provider = mkOption {
            type = types.str;
            example = "hcloud";
            description = "The provider that holds the machine: the provider module of that name creates it (hcloud, aws).";
          };
          stack = mkOption {
            type = types.str;
            description = "The stack that creates this machine's server.";
          };
          addressStack = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = "The stack that allocates this machine's public addresses, once, with their facts; the server stack then attaches them and writes no facts. null: the server's stack owns the addresses too (one lifecycle, test stacks).";
          };
          location = mkOption {
            type = types.str;
            example = "hel1";
            description = "Provider location (hcloud: a location; aws: an availability zone).";
          };
          type = mkOption {
            type = types.str;
            example = "cpx32";
            description = "Provider server type.";
          };
          arch = mkOption {
            type = types.enum ["x86_64" "aarch64"];
            default = "x86_64";
            description = "CPU architecture of the server type: picks the image.";
          };
          spot = mkOption {
            type = types.bool;
            default = false;
            description = "Run on spare capacity the provider may take back (aws: a one-time spot instance, terminated on interruption). Test machines only.";
          };
          ipv4 = mkOption {
            type = types.bool;
            default = false;
            description = "Whether the machine gets a public IPv4. IPv6 is always on.";
          };
          forwards = mkOption {
            type = types.bool;
            default = false;
            description = "The machine forwards packets that are not addressed to it (a router, an edge border). Providers that drop such packets by default are told not to (aws: the source/destination check).";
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
          firewalls = mkOption {
            type = types.listOf name;
            default = [];
            example = ["web"];
            description = "The named firewalls of its stack (`stacks.<stack>.firewalls`) this machine joins.";
          };
        };
      });
    };

    entries = mkOption {
      default = {};
      description = "Public entry addresses (e.g. for edge ECMP), keyed by entry name.";
      type = types.attrsOf (types.submodule {
        options = {
          provider = mkOption {
            type = types.str;
            example = "hcloud";
            description = "The provider that holds the address.";
          };
          stack = mkOption {
            type = types.str;
            description = "The stack that creates this address (in production, the address stack).";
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

    storageBoxes = mkOption {
      default = {};
      description = "Storage boxes (backup space reached over SSH, SMB or WebDAV), keyed by name. Each box and sub-account takes its password from a stack variable, never from Nix.";
      type = types.attrsOf (types.submodule {
        options = {
          provider = mkOption {
            type = types.str;
            example = "hcloud";
            description = "The provider that holds the box.";
          };
          stack = mkOption {
            type = types.str;
            description = "The stack that creates the box and writes its facts.";
          };
          location = mkOption {
            type = types.str;
            example = "fsn1";
            description = "Provider location.";
          };
          type = mkOption {
            type = types.str;
            example = "bx11";
            description = "Provider storage box type.";
          };
          access = access "the main account";
          snapshotPlan = mkOption {
            default = null;
            description = "Automatic snapshots, daily at the given UTC time; null: none.";
            type = types.nullOr (types.submodule {
              options = {
                hour = mkOption {
                  type = types.ints.between 0 23;
                  description = "Hour (UTC).";
                };
                minute = mkOption {
                  type = types.ints.between 0 59;
                  default = 0;
                  description = "Minute (UTC).";
                };
                maxSnapshots = mkOption {
                  type = types.ints.positive;
                  description = "Snapshots kept; the oldest goes first.";
                };
              };
            });
          };
          subaccounts = mkOption {
            default = {};
            description = "Sub-accounts, keyed by name, each confined to its own directory of the box.";
            type = types.attrsOf (types.submodule {
              options =
                {
                  homeDirectory = mkOption {
                    type = types.strMatching "[a-zA-Z0-9._/-]+";
                    example = "backup";
                    description = "The directory of the box the sub-account sees as its root (made when missing).";
                  };
                  readonly = mkOption {
                    type = types.bool;
                    default = false;
                    description = "Whether the sub-account may only read.";
                  };
                }
                // access "the sub-account";
            });
          };
        };
      });
    };
  };
}
