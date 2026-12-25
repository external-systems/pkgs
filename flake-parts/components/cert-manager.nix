# cert-manager component: the pinned chart (pkgs/cert-manager/values.nix)
# as one committed manifest with its CRDs, plus its airgap images. For
# tests and demos: a production cluster installs it by GitOps. Left to
# the consumer: the namespace (lib.cert-manager.namespace) and every
# Issuer.
import ./_chart-component.nix {
  name = "cert-manager";
  namespace = "cert-manager";
}
