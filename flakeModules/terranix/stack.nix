# lib.terranix.mkStack: one OpenTofu stack from a terranix module
# directory, the org way. flakeModules.terranix maps it over infra/*/;
# pkgs' own check runs it on ./fixture.
#
# Returns
#   configuration  config.tf.json (passthru.config: the evaluated attrs)
#   providers      the provider plugins, inferred from the stack's
#                  terraform.required_providers unless given
#   tofu           OpenTofu with exactly those plugins
#   wrapper        `tofu-<name>`: from the repo root, links the config
#                  into .tofu/<name>, enters it and runs tofu inside
#                  `varlock run` (credentials from 1Password, for this
#                  one command, redacted from the output)
#   validate       offline `tofu validate` (a check)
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
  varlockVersion,
  extraArgs ? {},
  extraModules ? [],
  # null: infer from required_providers. Else p: [ p.<ns>_<name> ... ].
  providers ? null,
}: let
  inherit (pkgs) lib;

  configuration = terranix.lib.terranixConfiguration {
    inherit pkgs;
    modules =
      [
        module
        (import ./state.nix {inherit state name;})
        ./facts.nix
      ]
      ++ extraModules;
    extraArgs = extraArgs // {stack = name;};
  };

  # "hetznercloud/hcloud" (or with a registry host) -> p.hetznercloud_hcloud,
  # nixpkgs' terraform-providers naming.
  pluginOf = p: local: req: let
    parts = lib.splitString "/" req.source;
    path = lib.takeEnd 2 parts;
    attr = "${lib.elemAt path 0}_${lib.elemAt path 1}";
  in
    p.${attr} or (throw "stack ${name}: provider ${local} (${req.source}) has no nixpkgs plugin terraform-providers.${attr}; set infra.stacks.${name}.providers");

  inferred = p: lib.mapAttrsToList (pluginOf p) (configuration.config.terraform.required_providers or {});

  tofu = pkgs.opentofu.withPlugins (
    if providers == null
    then inferred
    else providers
  );

  workdir = ".tofu/${name}";
in {
  inherit configuration tofu;
  providers =
    if providers == null
    then inferred
    else providers;

  wrapper = pkgs.writeShellApplication {
    name = "tofu-${name}";
    runtimeInputs = [tofu pkgs.bun pkgs.git];
    text = ''
      root="$(git rev-parse --show-toplevel)"
      mkdir -p "$root/${workdir}"
      ln -sf ${configuration} "$root/${workdir}/config.tf.json"
      cd "$root/${workdir}"
      # NixOS: the 1Password app only talks to the setgid op wrapper.
      if [ -x /run/wrappers/bin/op ]; then
        export PATH="/run/wrappers/bin:$PATH"
      fi
      exec bunx varlock@${varlockVersion} run --path "$root/${envSchemaDir}/" -- tofu "$@"
    '';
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
}
