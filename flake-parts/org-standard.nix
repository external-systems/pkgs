# pkgs dogfoods the org standard it exports: treefmt, docs and slides,
# VM tests, lock-sync and their checks. By path, not
# self.flakeModules.default: reading self here would recurse.
{inputs, ...}: {
  imports = [
    (import ../flakeModules/dev.nix {orgInputs = inputs;})
    ../documentation/flake-module.nix
  ];

  # pkgs owns the vm-test runner: test it with stub tests (no VM).
  vmTests.runnerSelfTest.enable = true;

  # flakeModules.python's builder on a one-CLI fixture workspace: the
  # shipped set stamps the commit count into the store name and the wheel
  # metadata; the check set keeps the pyproject version.
  perSystem = {
    lib,
    pkgs,
    ...
  }: let
    ws = inputs.self.lib.python.mkWorkspace {
      inherit pkgs;
      root = ../flakeModules/python/fixture;
      revCount = 7;
    };
    # flakeModules.terranix's builder on a one-resource fixture stack.
    mkFixture = name: module: test: teardownChecks:
      inputs.self.lib.terranix.mkStack {
        inherit pkgs name module test teardownChecks;
        state = {
          backend = "s3";
          bucket = "fixture-tfstate";
          region = "eu-central-1";
          prefix = "fixture-repo";
          endpoint = null;
          encryption = true;
        };
        envSchemaDir = "infra";
      };
    stack = mkFixture "fixture" ../flakeModules/terranix/fixture false {};
    # The same module as a test stack: the branch lock, up/down, and
    # teardown checks (one finds nothing, one finds a leftover).
    testStack = mkFixture "fixture-test" ../flakeModules/terranix/fixture true {
      clean = "true";
      leftover = "echo a-server";
    };
    # The AWS provider must not fall back to the state backend's
    # AWS_ACCESS_KEY_ID: a stack that leaves it keyless fails to evaluate.
    awsStack = provider:
      (mkFixture "aws" {
          terraform.required_providers.aws.source = "hashicorp/aws";
          inherit provider;
        }
        false {}).configuration.drvPath;
    awsKeyless = builtins.tryEval (awsStack {aws.region = "eu-central-1";});
    awsKeyed = builtins.tryEval (awsStack {
      aws = {
        region = "eu-central-1";
        access_key = "\${var.aws_access_key_id}";
        secret_key = "\${var.aws_secret_access_key}";
      };
    });
  in {
    # Generated config: the state module, encryption and the facts
    # output are there; the inferred provider validates offline.
    checks.terranix-module = pkgs.runCommand "terranix-module" {nativeBuildInputs = [pkgs.jq];} ''
      c=${stack.configuration}
      jq -e '.terraform.backend.s3.key == "fixture-repo/fixture/terraform.tfstate"' $c
      jq -e '.terraform.backend.s3.workspace_key_prefix == "fixture-repo/env:"' $c
      jq -e '.terraform.backend.s3.use_lockfile == true' $c
      jq -e '.terraform.backend.s3 | has("endpoints") or has("use_path_style") | not' $c
      jq -e '.terraform.encryption.state.enforced == true' $c
      jq -e '.output.facts.sensitive == false and .output.facts.value.keyId != null' $c
      jq -e '.resource.hcloud_ssh_key.admin.name == "fixture-admin"' $c
      test ${toString (builtins.length (stack.providers pkgs.terraform-providers))} = 1
      ls ${stack.validate} >/dev/null
      ls ${stack.noPreventDestroy} >/dev/null
      # Wrappers build (shellcheck on tofu-stack.sh and tofu-run.sh) and
      # carry the settings the shell reads.
      jq -e '. == {test: false, hasFacts: true}' ${stack.wrapper}/share/terranix/settings.json
      jq -e '. == {test: true, hasFacts: true}' ${testStack.wrapper}/share/terranix/settings.json
      test -x ${stack.wrapper}/bin/tofu-fixture
      # Only a test stack records the branch that applied it.
      jq -e '.resource | has("terraform_data") | not' $c
      t=${testStack.configuration}
      jq -e '.resource.terraform_data.test_branch.input == "''${var.test_branch}"' $t
      jq -e '.variable.test_branch.default == ""' $t
      ls ${testStack.validate} >/dev/null
      # Teardown checks: silent is clean, any output is a leftover.
      ${stack.teardownChecks}
      if ${testStack.teardownChecks} >out 2>err; then exit 1; fi
      grep -qx 'clean: none' out
      grep -qx 'leftover: left' err
      grep -qx '  a-server' err
      test ${lib.boolToString awsKeyless.success} = false
      test ${lib.boolToString awsKeyed.success} = true
      touch $out
    '';

    checks.python-module = pkgs.runCommand "python-module" {} ''
      test "${ws.shipSet.fixture.version}" = 0.1.7
      test "${ws.pythonSet.fixture.version}" = 0.1.0
      test "$(${ws.venv}/bin/fixture)" = "fixture 0.1.7"
      touch $out
    '';
  };
}
