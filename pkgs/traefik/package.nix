# nixpkgs' Traefik at a newer upstream release. checks.traefik-version
# holds pkgs/traefik-crds to this version: release and CRDs move together.
{
  fetchzip,
  traefik,
}:
traefik.overrideAttrs (finalAttrs: _: {
  version = "3.8.3";

  src = fetchzip {
    url = "https://github.com/traefik/traefik/releases/download/v${finalAttrs.version}/traefik-v${finalAttrs.version}.src.tar.gz";
    hash = "sha256-QAjKdU+LNhvLKbUeUFWE2NwjyXTNnqUkmlGyz93itJk=";
    stripRoot = false;
  };

  vendorHash = "sha256-H62z7vDsK1rjZZvWZ0veXfQh+JJlzLM2FEXRxdX329g=";
})
