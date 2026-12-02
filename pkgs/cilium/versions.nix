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
    "1.20.3" = import ./releases/1.20.3.nix;
    "1.20.4" = import ./releases/1.20.4.nix;
    "1.20.5" = import ./releases/1.20.5.nix;
  };
  default = "1.20.5";
in
  {
    inherit releases default;
    chartVersion = default;

    # Kubernetes minors the pinned Cilium supports (upstream support matrix
    # for the 1.20 series; every shipped release is 1.20.x). The D34
    # support-window gate — an eval warning in flake-parts/lib.nix
    # (componentSupport), never a check — warns when a pinned distro minor
    # is not listed.
    k8sMinors = ["1.33" "1.34" "1.35" "1.36" "1.37"];
  }
  // releases.${default}
