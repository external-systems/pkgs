# What the provider modules share inside a stack (terranix options, not
# part of the generated config):
#   infra.addresses       per machine, the tofu expressions of its
#                         addresses, set by the module that creates it;
#                         the DNS module reads them
#   infra.teardownChecks  named read-only commands that print nothing
#                         once the stack is destroyed; `down` and
#                         `teardown-check` run them inside the stack's
#                         own varlock run (stack.nix)
#   infra.admin.enable    the admins' access variables, declared once
#                         for every provider module that makes servers:
#                         var.admin_ssh_public_key and var.admin_cidrs
#                         (local.admin_cidrs, _v4 and _v6 as lists)
#   infra.cli             provider CLIs `cli <stack> <name>` runs with
#                         the stack's credentials (stack.nix)
# teardownChecks and cli reach stack.nix through terranix's `_meta`
# (never rendered to the JSON).
{
  config,
  lib,
  ...
}: let
  inherit (lib) mkOption types;
in {
  options.infra = {
    addresses = mkOption {
      type = types.attrsOf (types.submodule {
        options = {
          ipv4 = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = "The tofu expression of the machine's public IPv4, null without one.";
          };
          ipv6 = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = "The tofu expression of the machine's own IPv6.";
          };
        };
      });
      default = {};
      internal = true;
      description = "Per machine of this stack: its address expressions, for the DNS module.";
    };

    admin.enable = mkOption {
      type = types.bool;
      default = false;
      internal = true;
      description = "Declare the admin SSH key and CIDR variables (set by a provider module that creates servers).";
    };

    imageArchs = mkOption {
      type = types.listOf (types.enum ["x86_64" "aarch64"]);
      default = [];
      internal = true;
      description = "The architectures this stack boots the org NixOS image on (set by a provider module): what `image-upload <stack>` uploads by default.";
    };

    teardownChecks = mkOption {
      type = types.attrsOf types.str;
      default = {};
      description = "Named read-only shell commands that must print nothing after a destroy; run in the repo root with the stack's credentials.";
    };

    cli = mkOption {
      type = types.attrsOf types.str;
      default = {};
      description = "Provider CLIs by name: a shell command prefix, run as `<prefix> \"$@\"` with the stack's credentials (`cli <stack> <name> <args>`).";
    };
  };

  config = {
    _meta.infra = {inherit (config.infra) teardownChecks cli imageArchs;};

    variable = lib.mkIf config.infra.admin.enable {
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

    locals = lib.mkIf config.infra.admin.enable {
      admin_cidrs = "\${[for c in split(\",\", var.admin_cidrs) : trimspace(c)]}";
      admin_cidrs_v4 = "\${[for c in local.admin_cidrs : c if !strcontains(c, \":\")]}";
      admin_cidrs_v6 = "\${[for c in local.admin_cidrs : c if strcontains(c, \":\")]}";
    };
  };
}
