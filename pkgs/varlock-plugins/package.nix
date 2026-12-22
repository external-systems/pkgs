# varlock's plugins, pinned by hash: one directory per plugin, as varlock
# loads it from a path (`# @plugin(<path>/1password-plugin)`).
#
# A schema that names a plugin by package (`@plugin(@varlock/1password-plugin@2.0.6)`)
# makes varlock download it from npm at run time into the user's
# ~/.config/varlock, pinned by version only, and that code then sees
# every secret the schema resolves. From here it is a store path.
#
# The org shell (devenv/devenv.nix) and the tofu-<stack> wrappers link
# this to <repo>/.devenv/state/varlock-plugins, so a committed
# .env.schema names it by a relative path:
#   infra/_env/<env>/.env.schema  @plugin(../../../.devenv/state/varlock-plugins/1password-plugin)
#   .env.schema (repo root)       @plugin(./.devenv/state/varlock-plugins/1password-plugin)
# The npm releases are prebuilt and have no dependencies.
{
  lib,
  fetchurl,
  linkFarm,
  stdenvNoCC,
}: let
  plugin = {
    name,
    version,
    hash,
  }:
    stdenvNoCC.mkDerivation {
      pname = "varlock-${name}";
      inherit version;
      src = fetchurl {
        url = "https://registry.npmjs.org/@varlock/${name}/-/${name}-${version}.tgz";
        inherit hash;
      };
      installPhase = ''
        runHook preInstall
        mkdir -p $out
        cp -r dist package.json $out/
        runHook postInstall
      '';
      meta = {
        description = "varlock plugin ${name}";
        homepage = "https://varlock.dev";
        license = lib.licenses.mit;
      };
    };
in
  linkFarm "varlock-plugins" {
    "1password-plugin" = plugin {
      name = "1password-plugin";
      version = "2.0.6";
      hash = "sha256-z2yGYg//G+JeiszITynnXJ6iQ1JvqbHApBYvSt82DMk=";
    };
  }
