# lib.terranix.mkStack: one OpenTofu stack from a terranix module
# directory, the org way. flakeModules.terranix maps it over infra/*/;
# pkgs' own check runs it on ./fixture.
#
# Returns
#   configuration  config.tf.json (passthru.config: the evaluated attrs)
#   providers      the provider plugins, inferred from the stack's
#                  terraform.required_providers unless given
#   tofu           OpenTofu with exactly those plugins
#   wrapper        `tofu-<name>` (./tofu-stack.sh): the gates, then one
#                  `varlock run` per verb (credentials from 1Password,
#                  one approval, redacted from the output) of the runner
#                  (./tofu-run.sh): --plan, --destroy, --apply, --up,
#                  --down, --facts, or any tofu command. Also
#                  share/terranix/settings.json, what the shell reads
#   validate       offline `tofu validate` (a check)
#   noPreventDestroy  check: no resource has lifecycle.prevent_destroy
#                  (flakeModules.terranix runs it on test stacks)
{terranix}: {
  pkgs,
  name,
  # The stack's terranix module (infra/<name>, a directory with
  # default.nix).
  module,
  # The repo's `infra.state` (flakeModules.terranix).
  state,
  # Where varlock finds the .env.schema, relative to the repo root.
  envSchemaDir,
  # A test stack (infra.stacks.<name>.test): up/down, the branch lock.
  test ? false,
  extraArgs ? {},
  extraModules ? [],
  # null: infer from required_providers. Else p: [ p.<ns>_<name> ... ].
  providers ? null,
}: let
  inherit (pkgs) lib;

  # A test stack remembers the branch that applied it; the runner refuses
  # another branch's plan, which would change those objects.
  testBranch = {
    variable.test_branch = {
      type = "string";
      default = "";
      description = "The branch applying this test stack (set by tofu-<stack>).";
    };
    resource.terraform_data.test_branch.input = "\${var.test_branch}";
  };

  evaluated = terranix.lib.terranixConfiguration {
    inherit pkgs;
    modules =
      [
        module
        (import ./state.nix {inherit state name;})
        ./facts.nix
      ]
      ++ lib.optional test testBranch
      ++ extraModules;
    extraArgs = extraArgs // {stack = name;};
  };

  # The state backend reads AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY,
  # and so does the AWS provider by default: without a key of its own
  # the provider would run with the state key. Every provider "aws"
  # block (aliases too) must set access_key and secret_key, e.g. from
  # var.aws_access_key_id (TF_VAR_aws_access_key_id in .env.schema).
  usesAws = lib.any (req: lib.hasSuffix "hashicorp/aws" (req.source or "")) (lib.attrValues (evaluated.config.terraform.required_providers or {}));
  awsBlocks = lib.toList (evaluated.config.provider.aws or []);
  awsKeyless = lib.any (b: !(b ? access_key && b ? secret_key)) awsBlocks;
  configuration =
    lib.throwIf (state.backend == "s3" && usesAws && (awsBlocks == [] || awsKeyless))
    "stack ${name}: the AWS provider would use the state backend's AWS_ACCESS_KEY_ID; set provider.aws.access_key and secret_key from variables of its own (TF_VAR_aws_access_key_id, TF_VAR_aws_secret_access_key)"
    evaluated;

  # "hetznercloud/hcloud" (or with a registry host) -> p.hetznercloud_hcloud,
  # nixpkgs' terraform-providers naming.
  pluginOf = p: local: req: let
    parts = lib.splitString "/" req.source;
    path = lib.takeEnd 2 parts;
    attr = "${lib.elemAt path 0}_${lib.elemAt path 1}";
  in
    p.${attr} or (throw "stack ${name}: provider ${local} (${req.source}) has no nixpkgs plugin terraform-providers.${attr}; set infra.stacks.${name}.providers");

  inferred = p: lib.mapAttrsToList (pluginOf p) (evaluated.config.terraform.required_providers or {});

  tofu = pkgs.opentofu.withPlugins (
    if providers == null
    then inferred
    else providers
  );

  varlock = pkgs.callPackage ../../pkgs/varlock/package.nix {};
  hasFacts = evaluated.config.output ? facts;
  settings = {inherit test hasFacts;};

  runner = pkgs.writeShellApplication {
    name = "tofu-${name}-run";
    runtimeInputs = [tofu pkgs.jq pkgs.coreutils];
    runtimeEnv = {
      STACK = name;
      TEST = lib.boolToString test;
      HAS_FACTS = lib.boolToString hasFacts;
    };
    text = builtins.readFile ./tofu-run.sh;
  };
in {
  inherit configuration tofu settings;
  providers =
    if providers == null
    then inferred
    else providers;

  wrapper = pkgs.symlinkJoin {
    name = "tofu-${name}";
    meta.mainProgram = "tofu-${name}";
    paths = [
      (pkgs.writeShellApplication {
        name = "tofu-${name}";
        runtimeInputs = [pkgs.git pkgs.coreutils pkgs.gnused];
        runtimeEnv = {
          STACK = name;
          CONFIG = "${configuration}";
          TEST = lib.boolToString test;
          HAS_FACTS = lib.boolToString hasFacts;
          ENV_SCHEMA_DIR = envSchemaDir;
          RUNNER = "${runner}/bin/tofu-${name}-run";
          VARLOCK = "${varlock}/bin/varlock";
        };
        text = builtins.readFile ./tofu-stack.sh;
      })
      (pkgs.writeTextDir "share/terranix/settings.json" (builtins.toJSON settings))
    ];
  };

  # Provider schemas come from the Nix-built plugins, so this needs no
  # network and no credentials.
  validate = pkgs.runCommand "tofu-validate-${name}" {nativeBuildInputs = [tofu];} ''
    export HOME="$TMPDIR"
    cp ${configuration} config.tf.json
    tofu init -backend=false -input=false -no-color >/dev/null
    tofu validate -no-color
    touch "$out"
  '';

  noPreventDestroy = pkgs.runCommand "tofu-no-prevent-destroy-${name}" {nativeBuildInputs = [pkgs.jq];} ''
    found="$(jq -r '.resource // {} | to_entries[] | .key as $t | .value | to_entries[]
      | select(.value.lifecycle.prevent_destroy == true) | "\($t).\(.key)"' ${configuration})"
    if [ -n "$found" ]; then
      echo "stack ${name} is a test stack (infra.stacks.${name}.test) but protects from destroy:" >&2
      echo "$found" >&2
      exit 1
    fi
    touch "$out"
  '';
}
