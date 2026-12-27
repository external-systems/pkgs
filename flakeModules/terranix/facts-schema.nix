# Schema of infra/<stack>/facts.json: what a provider assigned, written
# by `apply` from the stack's one OpenTofu output, `facts` (the provider
# modules in ./providers set it). The same shape for every provider, and
# only what Nix needs at evaluation: addresses and prefixes, and the
# login (host and user) of each storage box account. No ids (a
# service that needs its own id reads the provider's metadata at run
# time) and no free-form keys: anything not declared here fails
# evaluation, so a stray (or secret) output never reaches a consumer
# unnoticed. terranix drops nulls from the output, so absent means null.
{lib, ...}: let
  inherit (lib) mkOption types;
  ipv6 = types.strMatching "[0-9a-f:]+";
  ipv6Prefix = types.strMatching "[0-9a-f:]+/[0-9]{1,3}";
  prefix = types.strMatching "[0-9a-f:.]+/[0-9]{1,3}";
  # How a storage box account is reached: no password, which stays in
  # the stack's credentials.
  login = {
    server = mkOption {
      type = types.strMatching "[a-z0-9.-]+";
      description = "Host name the account is reached at.";
    };
    username = mkOption {
      type = types.strMatching "[a-z0-9-]+";
      description = "The account's user name.";
    };
  };
in {
  options = {
    machines = mkOption {
      default = {};
      description = "Per machine, keyed like infra.fleet.machines.";
      type = types.attrsOf (types.submodule {
        options = {
          provider = mkOption {
            type = types.str;
            description = "Provider that holds the machine.";
          };
          location = mkOption {
            type = types.str;
            description = "Provider location of the machine's addresses.";
          };
          ipv4 = mkOption {
            type = types.nullOr (types.strMatching "[0-9.]+");
            default = null;
            description = "Public IPv4, null on an IPv6-only machine.";
          };
          ipv6 = mkOption {
            type = types.nullOr ipv6;
            default = null;
            description = "The machine's own public IPv6.";
          };
          privateIpv4 = mkOption {
            type = types.nullOr (types.strMatching "[0-9.]+");
            default = null;
            description = "The machine's address on its site's private network (hcloud: the stack's network; aws: the VPC); null where the stack has none. Reachable only inside the site.";
          };
          ipv6Prefix = mkOption {
            type = types.nullOr ipv6Prefix;
            default = null;
            description = "The IPv6 prefix the provider routes to the machine (hcloud: a /64); null where a machine gets single addresses (aws).";
          };
          gateway6 = mkOption {
            type = types.nullOr ipv6;
            default = null;
            description = "IPv6 default gateway where it is static (hcloud: link-local); null where the machine learns it (router advertisements).";
          };
          serverId = mkOption {
            type = types.nullOr (types.strMatching "[0-9]+");
            default = null;
            description = "The provider's id of the server (hcloud), for a service that moves a floating address to it at run time; null where the stack makes no server or the provider's module gives none.";
          };
        };
      });
    };

    entries = mkOption {
      default = {};
      description = "Per entry address, keyed like infra.fleet.entries.";
      type = types.attrsOf (types.submodule {
        options = {
          kind = mkOption {
            type = types.enum ["floating" "routed"];
            description = "As in infra.fleet.entries.";
          };
          provider = mkOption {
            type = types.str;
            description = "Provider that holds the address.";
          };
          prefix = mkOption {
            type = prefix;
            description = "The address or block (CIDR).";
          };
          holder = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = "The machine a routed entry is fixed to; null for a floating entry, whose holder floating-ip decides at run time.";
          };
        };
      });
    };

    storageBoxes = mkOption {
      default = {};
      description = "Per storage box, keyed like infra.fleet.storageBoxes.";
      type = types.attrsOf (types.submodule {
        options =
          {
            provider = mkOption {
              type = types.str;
              description = "Provider that holds the box.";
            };
            location = mkOption {
              type = types.str;
              description = "Provider location of the box.";
            };
            subaccounts = mkOption {
              default = {};
              description = "Per sub-account, keyed like the fleet's.";
              type = types.attrsOf (types.submodule {options = login;});
            };
          }
          // login;
      });
    };
  };
}
