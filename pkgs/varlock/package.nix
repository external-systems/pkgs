# varlock: loads .env.schema values (1Password references) into one
# command's environment, redacted from its output. The org's terranix
# stacks run every tofu call through it. The npm release is prebuilt and
# has no dependencies, so the tarball runs as is under Node. A plugin a
# schema names by package (@plugin(@varlock/...)) is fetched from npm at
# run time; org schemas name a path into ../varlock-plugins instead.
{
  lib,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
  nodejs_22,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "varlock";
  version = "1.26.0";

  src = fetchurl {
    url = "https://registry.npmjs.org/varlock/-/varlock-${finalAttrs.version}.tgz";
    hash = "sha256-wv8vavOK0o3BB05Mx7zkPPPHo6kMnkxBSQcXmmcjuoM=";
  };

  nativeBuildInputs = [makeWrapper];

  installPhase = ''
    runHook preInstall
    mkdir -p $out/lib/varlock $out/bin
    cp -r bin dist package.json $out/lib/varlock/
    makeWrapper ${nodejs_22}/bin/node $out/bin/varlock \
      --add-flags $out/lib/varlock/bin/cli.js
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    HOME="$TMPDIR" $out/bin/varlock --version | grep -F ${finalAttrs.version}
  '';

  meta = {
    description = "Schema-driven env vars with secret references, loaded per command";
    homepage = "https://varlock.dev";
    license = lib.licenses.mit;
    mainProgram = "varlock";
    platforms = lib.platforms.unix;
  };
})
