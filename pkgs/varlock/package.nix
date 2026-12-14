# varlock: loads .env.schema values (1Password references) into one
# command's environment, redacted from its output. The org's terranix
# stacks run every tofu call through it. The npm release is prebuilt and
# has no dependencies, so the tarball runs as is under Node. Plugins named
# in a schema (@plugin(...)) are fetched at run time into the user's
# varlock dir, pinned by the schema.
{
  lib,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
  nodejs_22,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "varlock";
  version = "1.24.0";

  src = fetchurl {
    url = "https://registry.npmjs.org/varlock/-/varlock-${finalAttrs.version}.tgz";
    hash = "sha256-yQ1zdlvLgebSRrJt3IjU0V96N9soeoPrSTsC4jk6Cdo=";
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
