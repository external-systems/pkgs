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
  perSystem = {pkgs, ...}: let
    ws = inputs.self.lib.python.mkWorkspace {
      inherit pkgs;
      root = ../flakeModules/python/fixture;
      revCount = 7;
    };
    # flakeModules.terranix's builder on a one-resource fixture stack.
    stack = inputs.self.lib.terranix.mkStack {
      inherit pkgs;
      name = "fixture";
      module = ../flakeModules/terranix/fixture;
      state = {
        backend = "hetzner-s3";
        bucket = "fixture-tfstate";
        location = "hel1";
        encryption = true;
      };
      envSchemaDir = "infra";
      varlockVersion = "1.24.0";
    };
  in {
    # Generated config: the state module, encryption and the facts
    # output are there; the inferred provider validates offline.
    checks.terranix-module = pkgs.runCommand "terranix-module" {nativeBuildInputs = [pkgs.jq];} ''
      c=${stack.configuration}
      jq -e '.terraform.backend.s3.key == "fixture/terraform.tfstate"' $c
      jq -e '.terraform.backend.s3.use_lockfile == true' $c
      jq -e '.terraform.encryption.state.enforced == true' $c
      jq -e '.output.facts.sensitive == false and .output.facts.value.keyId != null' $c
      jq -e '.resource.hcloud_ssh_key.admin.name == "fixture-admin"' $c
      test ${toString (builtins.length (stack.providers pkgs.terraform-providers))} = 1
      ls ${stack.validate} >/dev/null
      ls ${stack.noPreventDestroy} >/dev/null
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
