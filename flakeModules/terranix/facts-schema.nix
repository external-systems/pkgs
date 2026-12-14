# Schema of infra/<stack>/facts.json: what a provider assigned, written
# by `apply` from the stack's one OpenTofu output, `facts` (the provider
# modules in ./providers set it). The same shape for every provider. No
# free-form keys: anything not declared here fails evaluation, so a stray
# (or secret) output never reaches a consumer unnoticed.
{lib, ...}: let
  inherit (lib) mkOption types;
  ipv6 = types.strMatching "[0-9a-f:]+";
  ipv6Prefix = types.strMatching "[0-9a-f:]+/[0-9]{1,3}";
  prefix = types.strMatching "[0-9a-f:.]+/[0-9]{1,3}";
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
          providerId = mkOption {
            type = types.str;
            description = "The provider's id of the server (floating-ip `target`).";
          };
          location = mkOption {
            type = types.str;
            description = "Provider location the server runs in.";
          };
          ipv4 = mkOption {
            type = types.nullOr (types.strMatching "[0-9.]+");
            # terranix drops nulls from the output, so absent means null.
            default = null;
            description = "Public IPv4, null on an IPv6-only machine.";
          };
          ipv6 = mkOption {
            type = ipv6;
            description = "The machine's own IPv6 (the provider's ::1 of its prefix).";
          };
          ipv6Prefix = mkOption {
            type = ipv6Prefix;
            description = "The IPv6 prefix the provider gives the machine (a /64).";
          };
          gateway6 = mkOption {
            type = ipv6;
            description = "IPv6 default gateway (link-local on Hetzner).";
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
          providerId = mkOption {
            type = types.str;
            description = "The provider's id of the address.";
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
  };
}
