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
#                         local.admin_ssh_public_key (the repo's
#                         infra.adminKeys file of the stack's
#                         environment; without one,
#                         var.admin_ssh_public_key) and var.admin_cidrs
#                         (local.admin_cidrs, _v4 and _v6 as lists)
#   infra.cli             provider CLIs `cli <stack> <name>` runs with
#                         the stack's credentials (stack.nix)
#   infra.claimed         what of the fleet each enabled provider module
#                         creates in this stack. A fleet object nobody
#                         claims (a typo in `provider`, a kind no module
#                         makes, a module left off) fails the stack: it
#                         would be created nowhere, or planned away
#   infra.env             environment variables the stack's providers
#                         read (HCLOUD_TOKEN, ...): checks.tofu-env-<stack>
#                         looks for them in the stack's .env.schema
#   infra.serial          per resource type, the attributes whose change
#                         stops a machine: `apply` refuses a plan that
#                         changes them on more than one resource
# teardownChecks, cli, env and serial reach stack.nix through terranix's
# `_meta` (never rendered to the JSON).
{
  config,
  lib,
  stack,
  infra,
  adminSshPublicKey,
  ...
}: let
  inherit (lib) mkOption types;
  kinds = ["machines" "addressed" "entries" "storageBoxes"];
  # Without a fleet there is nothing to claim.
  of =
    if infra == null
    then lib.genAttrs kinds (_: {})
    else infra.ofStack stack;
  unclaimed =
    lib.concatMap (kind:
      map (name: "${kind}.${name} (provider ${of.${kind}.${name}.provider})")
      (lib.subtractLists config.infra.claimed.${kind} (lib.attrNames of.${kind})))
    kinds;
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

    claimed = lib.genAttrs kinds (kind:
      mkOption {
        type = types.listOf types.str;
        default = [];
        internal = true;
        description = "The fleet ${kind} of this stack an enabled provider module creates (`addressed`: the machines whose addresses it owns).";
      });

    env = mkOption {
      type = types.listOf types.str;
      default = [];
      example = ["HCLOUD_TOKEN"];
      description = "Environment variables the stack's providers read. `checks.tofu-env-<stack>` fails when the stack's .env.schema lacks one.";
    };

    serial = mkOption {
      type = types.attrsOf (types.listOf types.str);
      default = {};
      example = {hcloud_server = ["server_type"];};
      description = "Per resource type, the attributes whose change stops the machine (a resize). `apply` refuses a plan that changes them on more than one resource: plan one with `-target`.";
    };
  };

  config = {
    _meta.infra = {inherit (config.infra) teardownChecks cli imageArchs env serial;};

    assertions = [
      {
        assertion = unclaimed == [];
        message = "stack ${stack}: nothing creates ${lib.concatStringsSep ", " unclaimed}. Fix the object's `provider` or `kind` in infra.fleet, or enable its provider module in infra/${stack}/default.nix";
      }
    ];

    variable = lib.mkIf config.infra.admin.enable ({
        admin_cidrs = {
          type = "string";
          sensitive = true;
          description = "Comma-separated CIDRs SSH is open to (TF_VAR_admin_cidrs).";
        };
      }
      # Only a repo without infra.adminKeys still hands the key in.
      // lib.optionalAttrs (adminSshPublicKey == null) {
        admin_ssh_public_key = {
          type = "string";
          description = "The admins' SSH public key, the servers' root key (TF_VAR_admin_ssh_public_key).";
        };
      });

    locals = lib.mkIf config.infra.admin.enable {
      # One source for the key new servers get and the key the clan's
      # machines accept: the repo's file. It is public, so a literal.
      admin_ssh_public_key =
        if adminSshPublicKey == null
        then "\${var.admin_ssh_public_key}"
        else adminSshPublicKey;
      admin_cidrs = "\${[for c in split(\",\", var.admin_cidrs) : trimspace(c)]}";
      admin_cidrs_v4 = "\${[for c in local.admin_cidrs : c if !strcontains(c, \":\")]}";
      admin_cidrs_v6 = "\${[for c in local.admin_cidrs : c if strcontains(c, \":\")]}";
    };
  };
}
