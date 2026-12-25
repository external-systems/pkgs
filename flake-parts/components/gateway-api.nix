# Gateway API CRDs, standard channel, for clusters an `ingress` instance
# reads (clanServices specs/ingress.md §10.2).
import ./_crds.nix {
  name = "gateway-api";
  crds = map (kind: "${kind}.gateway.networking.k8s.io") [
    "backendtlspolicies"
    "gatewayclasses"
    "gateways"
    "grpcroutes"
    "httproutes"
    "listenersets"
    "referencegrants"
    "tcproutes"
    "tlsroutes"
    "udproutes"
  ];
}
