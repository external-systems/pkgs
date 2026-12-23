# hcloud-csi-driver pins: the chart (`hcloud-csi`), its images and the
# Kubernetes minors upstream supports. The profile is values.nix.
# `releases` is keyed by chart version (the chart and the driver share
# it), `default` names the newest; the flat attributes are the default
# release.
let
  releases."2.25.0" = import ./releases/2.25.0.nix;
  default = "2.25.0";
in
  {
    inherit releases default;
    chartVersion = default;

    # Kubernetes minors the driver supports (upstream
    # docs/kubernetes/reference/version-policy.md at v2.25.0: 1.34 to 1.37
    # for v2.23.0 and later). lib.versions.componentSupport reads this
    # list (SPEC D34).
    k8sMinors = ["1.34" "1.35" "1.36" "1.37"];
  }
  // releases.${default}
