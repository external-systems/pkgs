# nixpkgs' Traefik at a newer upstream release. checks.traefik-version
# holds pkgs/traefik-crds to this version: release and CRDs move together.
{
  fetchzip,
  traefik,
}:
traefik.overrideAttrs (finalAttrs: old: {
  version = "3.8.3";

  src = fetchzip {
    url = "https://github.com/traefik/traefik/releases/download/v${finalAttrs.version}/traefik-v${finalAttrs.version}.src.tar.gz";
    hash = "sha256-QAjKdU+LNhvLKbUeUFWE2NwjyXTNnqUkmlGyz93itJk=";
    stripRoot = false;
  };

  vendorHash = "sha256-H62z7vDsK1rjZZvWZ0veXfQh+JJlzLM2FEXRxdX329g=";

  # Routes of every namespace without the right to read every Secret: a
  # setting upstream does not have. vm-tests/traefik-secret-namespaces.nix
  # proves it, checks.traefik-secret-namespaces runs its Go tests.
  patches = (old.patches or []) ++ [./secret-namespaces.patch];
})
