# OpenTofu stacks from terranix, by convention: a repo with
# infra/<stack>/default.nix gets, with no Nix of its own,
#   packages.tofu-<stack>         tofu for that stack: config linked into
#                                 .tofu/<stack>, run inside `varlock run`
#                                 (credentials from 1Password, per command)
#   checks.tofu-validate-<stack>  offline `tofu validate`
#   checks.tofu-test-stack-<stack> a test stack (infra.stacks.<s>.test)
#                                 has no prevent_destroy
#   packages.state-check          proves the state bucket's versioning,
#                                 the repo's prefix and the lock, with the
#                                 repo's own key (infra.state.backend = "s3")
#   legacyPackages.infra.<stack>  configuration, tofu and providers, for
#                                 inspection (nix build .#infra.<stack>.configuration)
# The shell side (plan, apply, facts, tofu, env-check, state-check,
# and the apply gates) is the devenv module org-pkgs/devenv/terranix.
#
# A stack is a terranix module. It gets the module args `stack` (its
# name) and `infra.extraArgs`/its own `extraArgs`, plus the state module
# (backend + encryption, ./terranix/state.nix) and the opt-in `infra.facts`
# output (./terranix/facts.nix). Providers come from its own
# terraform.required_providers. Credentials: infra/.env.schema, or
# infra/<stack>/.env.schema when the stack has its own.
#
# The builder is ./terranix/stack.nix (also lib.terranix.mkStack), bound
# to THIS flake's terranix pin: a repo declares no terranix input. Lazy:
# a repo without infra/ never fetches terranix.
{orgInputs}: {
  config,
  lib,
  self,
  ...
}: let
  inherit (lib) mkOption types;
  cfg = config.infra;
  root = "${self}/infra";
  discovered =
    if builtins.pathExists root
    then lib.attrNames (lib.filterAttrs (name: type: type == "directory" && builtins.pathExists "${root}/${name}/default.nix") (builtins.readDir root))
    else [];
  mkStack = import ./terranix/stack.nix {inherit (orgInputs) terranix;};
  # Every stack reads the state settings through here.
  state =
    lib.throwIf (cfg.state.backend == "s3" && (cfg.state.bucket == null || cfg.state.region == null || cfg.state.prefix == null))
    "infra.state: backend s3 needs bucket, region and prefix"
    cfg.state;
in {
  key = "external-systems/pkgs#flakeModules.terranix";

  options.infra = {
    enable = mkOption {
      type = types.bool;
      default = discovered != [];
      defaultText = lib.literalMD "`true` when infra/<stack>/default.nix exists";
      description = "OpenTofu stacks from infra/<stack>/ (terranix).";
    };

    stacks = mkOption {
      description = "Per-stack settings. Every infra/<stack>/default.nix is a stack; set entries here only to change a default.";
      default = {};
      type = types.attrsOf (types.submodule {
        options = {
          providers = mkOption {
            type = types.nullOr (types.functionTo (types.listOf types.package));
            default = null;
            example = lib.literalExpression "p: [p.hetznercloud_hcloud]";
            description = "Provider plugins (nixpkgs terraform-providers). null: inferred from the stack's terraform.required_providers.";
          };
          extraArgs = mkOption {
            type = types.attrsOf types.raw;
            default = {};
            description = "Module args for this stack only, on top of infra.extraArgs.";
          };
          extraModules = mkOption {
            type = types.listOf types.deferredModule;
            default = [];
            description = "Terranix modules added to this stack.";
          };
          test = mkOption {
            type = types.bool;
            default = false;
            description = ''
              A test stack: brought up and torn down whole (agents may
              apply and destroy it; the repo's AGENTS.md says so). Its
              check `tofu-test-stack-<stack>` fails when any resource has
              lifecycle.prevent_destroy, and the shell marks its plans.
            '';
          };
        };
      });
    };

    extraArgs = mkOption {
      type = types.attrsOf types.raw;
      default = {};
      description = "Module args every stack gets (a repo's own data, e.g. its fleet).";
    };

    state = {
      backend = mkOption {
        type = types.nullOr (types.enum ["s3"]);
        default = null;
        description = "Where every stack keeps its state. s3: an S3 bucket (AWS unless `endpoint` is set). null: local, in .tofu/<stack> (fixtures and experiments only).";
      };
      bucket = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "s3: the bucket. The org shares one versioned bucket; each repo keeps its stacks under its own `prefix`.";
      };
      region = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "eu-central-1";
        description = "s3: the bucket's region.";
      };
      prefix = mkOption {
        type = types.nullOr types.str;
        default = null;
        example = "infrastructure";
        description = "s3: this repo's key prefix, by convention the repo name. Keys: <prefix>/<stack>/terraform.tfstate; workspaces under <prefix>/env:. The repo's IAM user is limited to it.";
      };
      endpoint = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "s3: an S3-compatible endpoint URL instead of AWS (path style, AWS-only checks skipped).";
      };
      encryption = mkOption {
        type = types.bool;
        default = true;
        description = "Encrypt state and plans (enforced), passphrase TF_VAR_state_passphrase.";
      };
    };

    varlockVersion = mkOption {
      type = types.str;
      default = "1.24.0";
      description = "varlock release every run uses (bunx). Keep in step with org-pkgs/devenv/terranix.";
    };
  };

  config = lib.mkIf cfg.enable {
    infra.stacks = lib.genAttrs discovered (_: {});

    perSystem = {pkgs, ...}: let
      stacks = lib.mapAttrs (name: s:
        mkStack {
          inherit pkgs name;
          inherit (s) providers extraModules;
          inherit state;
          inherit (cfg) varlockVersion;
          module = "${root}/${name}";
          extraArgs = cfg.extraArgs // s.extraArgs;
          envSchemaDir =
            if builtins.pathExists "${root}/${name}/.env.schema"
            then "infra/${name}"
            else "infra";
        })
      cfg.stacks;
    in {
      packages =
        lib.mapAttrs' (name: s: lib.nameValuePair "tofu-${name}" s.wrapper) stacks
        // lib.optionalAttrs (cfg.state.backend == "s3") {
          state-check = pkgs.writeShellApplication {
            name = "state-check";
            runtimeInputs = [pkgs.awscli2 pkgs.coreutils];
            text = builtins.readFile ./terranix/state-check-s3.sh;
            runtimeEnv = {
              BUCKET = state.bucket;
              REGION = state.region;
              PREFIX = state.prefix;
              # Empty: AWS.
              ENDPOINT = toString state.endpoint;
            };
          };
        };

      checks =
        lib.mapAttrs' (name: s: lib.nameValuePair "tofu-validate-${name}" s.validate) stacks
        // lib.mapAttrs' (name: s: lib.nameValuePair "tofu-test-stack-${name}" s.noPreventDestroy)
        (lib.filterAttrs (name: _: cfg.stacks.${name}.test) stacks);

      # settings: what the shell (org-pkgs/devenv/terranix) reads.
      legacyPackages.infra = lib.mapAttrs (name: s: s // {settings = {inherit (cfg.stacks.${name}) test;};}) stacks;
    };
  };
}
