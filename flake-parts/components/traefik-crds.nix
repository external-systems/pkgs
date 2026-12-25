# Traefik's CRDs, at the version of packages.traefik
# (checks.traefik-version, flake-parts/components/ingress.nix).
import ./_crds.nix {
  name = "traefik-crds";
  crds = map (kind: "${kind}.traefik.io") [
    "ingressroutes"
    "ingressroutetcps"
    "ingressrouteudps"
    "middlewares"
    "middlewaretcps"
    "serverstransports"
    "serverstransporttcps"
    "tlsoptions"
    "tlsstores"
    "traefikservices"
  ];
}
