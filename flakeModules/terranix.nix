# OpenTofu stacks from terranix, by convention: a repo with
# infra/<stack>/default.nix gets, with no Nix of its own,
#   packages.tofu-<stack>         tofu for that stack: config linked into
#                                 .tofu/<stack>, run inside `varlock run`
#                                 (credentials from 1Password, per command)
#   checks.tofu-validate-<stack>  offline `tofu validate`
#   checks.tofu-test-stack-<stack> a test stack (infra.stacks.<s>.test)
#                                 has no prevent_destroy
#   checks.tofu-env-<stack>       the stack's .env.schema (and what it
#                                 imports) names every variable a run
#                                 needs: no 1Password read, no value
#   packages.state-check          proves the state bucket's versioning,
#                                 the repo's prefix and the lock, with the
#                                 repo's own key (infra.state.backend = "s3")
#   legacyPackages.infra.<stack>  configuration, tofu and providers, for
#                                 inspection (nix build .#infra.<stack>.configuration)
#   legacyPackages.infraOrder     every stack's settings, in apply order
#                                 (infra.stacks.<s>.dependsOn)
#   legacyPackages.infraSecrets   per environment, the 1Password items
#                                 `op-bootstrap <environment>` makes
#                                 (infra.secrets)
# With an `infra.fleet` (meta.name set) also
#   infra.join (read-only)        the join of the fleet and every
#                                 infra/<stack>/facts.json (./terranix/join.nix);
#                                 a repo publishes it, e.g.
#                                 `flake.lib.infra = config.infra.join;`
#   checks.fleet                  fails on any mismatch between them
# The verbs and the apply gates live in the tofu-<stack> wrapper
# (./terranix/tofu-stack.sh); the shell scripts (plan, destroy, apply,
# up, down, teardown-check, facts, tofu, env-check, state-check) are the
# devenv module org-pkgs/devenv/terranix.
#
# A stack is a terranix module. It gets the module args `stack` (its
# name), `fleet` and `infra` (the fleet and the join, null without a
# fleet) and `infra.extraArgs`/its own `extraArgs`, the org provider
# modules (./terranix/providers: infra.hcloud, infra.aws,
# infra.dns.cloudflare, off until enabled), plus the state module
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
  hasFleet = cfg.fleet.meta.name != null;
  join = import ./terranix/join.nix {
    inherit lib root;
    inherit (cfg) fleet;
    known = lib.attrNames cfg.stacks;
  };
  # What a stack waits for: what it declares, plus the stacks its
  # machines take their addresses from.
  dependsOnOf = name:
    lib.unique (cfg.stacks.${name}.dependsOn ++ lib.optionals hasFleet (join.ofStack name).needs);
  # Every stack after the stacks it depends on.
  ordered = let
    sorted = lib.toposort (a: b: lib.elem a (dependsOnOf b)) (lib.attrNames cfg.stacks);
  in
    sorted.result or (throw "infra.stacks: dependsOn has a cycle through ${lib.concatStringsSep ", " sorted.cycle}");
  # The variable names a .env.schema defines, with those of the schemas
  # it imports (`# @import(../_env/prod/.env.schema)`). Names only.
  schemaNames = file: let
    lines = lib.splitString "\n" (builtins.readFile file);
    name = line: builtins.match "([A-Za-z_][A-Za-z0-9_]*)=.*" line;
    imported = line: builtins.match "# *@import\\((.*)\\).*" line;
  in
    lib.concatMap (line:
      if name line != null
      then name line
      else if imported line != null
      then schemaNames "${dirOf file}/${lib.head (imported line)}"
      else [])
    lines;
  # Where a stack without an environment finds its admin keys.
  envName = environment:
    if environment == null
    then "default"
    else environment;
  # A stack's own .env.schema, else the repo's one for every stack.
  envSchemaDirOf = name:
    if builtins.pathExists "${root}/${name}/.env.schema"
    then "infra/${name}"
    else "infra";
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

    secrets = mkOption {
      default = {};
      description = ''
        Per environment, the 1Password items its tooling reads (the
        `op://` references of its .env.schema files), for the devenv
        script `op-bootstrap <environment>`: it makes every missing item
        and prints no secret. Items that exist are left alone.
      '';
      type = types.attrsOf (types.submodule {
        options = {
          account = mkOption {
            type = types.str;
            example = "my.1password.com";
            description = "The 1Password account (sign-in address), as in the .env.schema's @initOp.";
          };
          vault = mkOption {
            type = types.str;
            description = "The vault the items live in.";
          };
          items = mkOption {
            default = {};
            description = "The items, keyed by title.";
            type = types.attrsOf (types.submodule {
              options = {
                kind = mkOption {
                  type = types.enum ["passphrase" "password" "age-key" "prompt" "secret-prompt" "key-pair-prompt"];
                  description = ''
                    passphrase: 64 random characters (Password, field
                    `password`). password: 32 characters with upper and
                    lower case, a digit and one of `-_.+` (Password; fits
                    Hetzner's storage box policy). age-key: a new age key
                    (API Credential: `credential` the secret, `public key`
                    the public half). prompt: a value typed visibly
                    (API Credential `credential`, concealed).
                    secret-prompt: the same at a hidden prompt.
                    key-pair-prompt: an id typed visibly (`username`) and
                    a secret at a hidden prompt (`credential`), e.g. an
                    AWS access key.
                  '';
                };
                description = mkOption {
                  type = types.str;
                  default = "";
                  description = "Shown before the item is made (what it is, where the value comes from).";
                };
              };
            });
          };
        };
      });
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
              lifecycle.prevent_destroy; it gets `up`/`down`, and it
              records the branch that applied it (terraform_data.test_branch)
              so another branch's plan is refused.
            '';
          };
          environment = mkOption {
            type = types.nullOr (types.strMatching "[a-z][a-z0-9-]*");
            default = null;
            example = "test";
            description = ''
              The stack's environment (test, prod, ...). Its state lives
              under <prefix>/<environment>/<stack>/, so each environment
              can have its own IAM user, and its credentials come from
              that environment's vault (the stack's .env.schema). null:
              state directly under the prefix.
            '';
          };
          dependsOn = mkOption {
            type = types.listOf types.str;
            default = [];
            description = ''
              Stacks applied before this one and destroyed after it
              (`plan-all`, `up-all`, `down-all`). The stack a machine
              takes its addresses from (infra.fleet `addressStack`) is
              added by itself. A stack reads another stack's committed
              facts through the module arg `infra`.
            '';
          };
          teardownChecks = mkOption {
            type = types.functionTo (types.attrsOf types.str);
            default = _: {};
            example = lib.literalExpression ''
              pkgs: {
                servers = "''${pkgs.hcloud}/bin/hcloud server list -o noheader -l stack=clan-test";
              }
            '';
            description = ''
              pkgs -> named shell commands that must print nothing after a
              destroy: what they print is something the destroy left.
              `down <stack>` and `teardown-check <stack>` run them in the
              repo root inside the stack's own `varlock run`, so the
              provider tokens of its .env.schema are set and the check
              costs no extra 1Password approval. Read-only commands only.
            '';
          };
        };
      });
    };

    extraArgs = mkOption {
      type = types.attrsOf types.raw;
      default = {};
      description = "Module args every stack gets (a repo's own data).";
    };

    adminKeys = mkOption {
      type = types.attrsOf (types.coercedTo types.path lib.singleton (types.nonEmptyListOf types.path));
      default = {};
      example = lib.literalExpression "{ prod = [../keys/prod.pub ../keys/prod-old.pub]; }";
      description = ''
        Per environment (a stack's `environment`; "default" for stacks
        without one), the admin SSH public keys: one file, or a list.
        The first is the one source of the admins' key: a stack of that
        environment uploads it as the key new servers get (no
        TF_VAR_admin_ssh_public_key), and an infra clan's deploy
        addresses name it. An infra clan's machines accept all of them
        for root. A list is how a key changes without a lockout: list
        the new key second and deploy every machine, then put it first
        and drop the old one. The private halves live in 1Password,
        served by its SSH agent. Keep the files in keys/
        (clanServices/devenv/clan copies keys/*.pub where ssh accepts them).
      '';
    };

    join = mkOption {
      type = types.raw;
      readOnly = true;
      default = join;
      defaultText = lib.literalMD "the join of `infra.fleet` and every `infra/<stack>/facts.json`";
      description = "fleet, facts, machines, entries, storageBoxes, missing, errors, ofStack (./terranix/join.nix). Also the module arg `infra` of every stack.";
    };

    fleet = mkOption {
      type = types.submodule ./terranix/fleet-schema.nix;
      default = {};
      description = ''
        The intent: machines and entry addresses, the stacks that create
        them, public names. The provider modules create what is here;
        `infra.join` joins it with the facts; `checks.fleet` checks
        both. A repo adds fields of its own by declaring them again
        (./terranix/fleet-schema.nix shows how).
      '';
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
  };

  config = lib.mkIf cfg.enable {
    infra.stacks = lib.genAttrs discovered (_: {});

    perSystem = {pkgs, ...}: let
      stacks =
        lib.mapAttrs (name: s:
          mkStack {
            inherit pkgs name;
            inherit (s) providers extraModules;
            inherit state;
            inherit (s) test environment;
            dependsOn = dependsOnOf name;
            teardownChecks = s.teardownChecks pkgs;
            module = "${root}/${name}";
            extraArgs =
              lib.optionalAttrs hasFleet {
                inherit (cfg) fleet;
                infra = join;
              }
              // lib.optionalAttrs (cfg.adminKeys ? ${envName s.environment}) {
                # Type and key only: a provider replaces its key object
                # when the comment changes, and the comment is no key.
                adminSshPublicKey = lib.concatStringsSep " " (lib.take 2 (lib.splitString " " (lib.fileContents (lib.head cfg.adminKeys.${envName s.environment}))));
              }
              // cfg.extraArgs
              // s.extraArgs;
            envSchemaDir = envSchemaDirOf name;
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
        lib.optionalAttrs hasFleet {
          # The fleet and every facts.json against their schemas and each
          # other. Machines without facts are fine until their stack's
          # first apply.
          fleet = let
            report = lib.concatMapStrings (e: "  ${e}\n") join.errors;
          in
            pkgs.runCommand "fleet" {} (
              # deepSeq: every field against its schema, not only the
              # ones `errors` reads.
              if builtins.deepSeq [join.fleet join.facts] join.errors == []
              then ''
                echo ${lib.escapeShellArg "fleet ok; without facts yet: ${lib.concatStringsSep ", " join.missing}"}
                touch "$out"
              ''
              else ''
                printf '%s' ${lib.escapeShellArg report} >&2
                exit 1
              ''
            );
        }
        // lib.mapAttrs' (name: s: lib.nameValuePair "tofu-validate-${name}" s.validate) stacks
        # A variable the schema lacks fails here, not at the first plan
        # after a 1Password approval.
        // lib.mapAttrs' (name: s: let
          schema = "${self}/${envSchemaDirOf name}/.env.schema";
          defined =
            if builtins.pathExists schema
            then schemaNames schema
            else [];
          lacking = lib.subtractLists defined s.requiredEnv;
        in
          lib.nameValuePair "tofu-env-${name}" (pkgs.runCommand "tofu-env-${name}" {} (
            if lacking == []
            then ''touch "$out"''
            else ''
              echo ${lib.escapeShellArg "stack ${name}: ${envSchemaDirOf name}/.env.schema does not define ${lib.concatStringsSep ", " lacking}"} >&2
              exit 1
            ''
          )))
        stacks
        // lib.mapAttrs' (name: s: lib.nameValuePair "tofu-test-stack-${name}" s.noPreventDestroy)
        (lib.filterAttrs (name: _: cfg.stacks.${name}.test) stacks);

      # Inspection: configuration, tofu, providers, settings, wrapper.
      legacyPackages = {
        infra = stacks;
        # Every stack in apply order, for the -all verbs.
        infraOrder = map (name: {inherit name;} // stacks.${name}.settings) ordered;
        infraSecrets = cfg.secrets;
      };
    };
  };
}
