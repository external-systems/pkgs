# Cilium component pins (SPEC §5.4/D26). The canonical fleet-uniform profile
# lives in values.nix; per-cluster variation is the consumer's layer-2
# kubenix module merging, never values here.
#
# Several releases ship side by side so a consumer can stage an upgrade
# (and test one) inside one evaluation: `releases` is keyed by chart
# version, `default` names the newest. The flat attributes (`chartVersion`,
# `chartUrl`, `chartHash`, `images`) are the default release.
let
  releases = {
    "1.20.4" = import ./releases/1.20.4.nix;
    "1.20.5" = import ./releases/1.20.5.nix;
  };
  default = "1.20.5";
in
  {
    inherit releases default;
    chartVersion = default;

    # Kubernetes minors the pinned Cilium supports: the upstream support
    # matrix of the 1.20 series (docs.cilium.io v1.20, "Kubernetes
    # compatibility"); every shipped release is 1.20.x. 1.37 is not listed
    # yet. lib.versions.supportedMinors and defaultMinor read this list
    # (SPEC D34); the consumer refuses an unlisted minor.
    k8sMinors = ["1.33" "1.34" "1.35" "1.36"];
  }
  // releases.${default}
