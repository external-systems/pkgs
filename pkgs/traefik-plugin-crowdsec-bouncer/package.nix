# The CrowdSec bouncer as a Traefik LOCAL plugin: Traefik interprets the
# Go source, and downloads nothing at start. It reads a local plugin from
# ./plugins-local/src/<module> of its working directory, so run Traefik
# with this package as that directory (or link plugins-local into it).
# The dependencies are vendored in the plugin's repository.
{
  lib,
  fetchFromGitHub,
  go,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "traefik-plugin-crowdsec-bouncer";
  version = "1.8.5";

  src = fetchFromGitHub {
    owner = "maxlerebourg";
    repo = "crowdsec-bouncer-traefik-plugin";
    tag = "v${finalAttrs.version}";
    hash = "sha256-aBviQIkPVn1jL4Un16xxcfGml6Da/3FAaBOlNJTsZBU=";
  };

  # An IPv6 client has a whole /64. The plugin compares single addresses;
  # this makes a decision for a /64's first address count for all of it,
  # which is how clanServices' engine bans.
  patches = [./ipv6-network.patch];

  dontConfigure = true;
  dontBuild = true;

  nativeCheckInputs = [go];
  doCheck = true;
  checkPhase = ''
    runHook preCheck
    CGO_ENABLED=0 HOME=$TMPDIR GOFLAGS=-mod=vendor go test ./pkg/ip ./pkg/cache .
    runHook postCheck
  '';

  installPhase = ''
    runHook preInstall
    dir=$out/plugins-local/src/${finalAttrs.passthru.moduleName}
    mkdir -p "$dir"
    cp -r . "$dir"
    grep -qx "module ${finalAttrs.passthru.moduleName}" "$dir/go.mod"
    test -f "$dir/.traefik.yml"
    test -d "$dir/vendor"
    runHook postInstall
  '';

  # The `moduleName` of `experimental.localPlugins.<name>`.
  passthru.moduleName = "github.com/maxlerebourg/crowdsec-bouncer-traefik-plugin";

  meta = {
    description = "CrowdSec bouncer middleware for Traefik, as a local plugin";
    homepage = "https://github.com/maxlerebourg/crowdsec-bouncer-traefik-plugin";
    changelog = "https://github.com/maxlerebourg/crowdsec-bouncer-traefik-plugin/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
})
