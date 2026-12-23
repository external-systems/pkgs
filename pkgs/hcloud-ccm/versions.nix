# hcloud-cloud-controller-manager pins: the chart, its image and the
# Kubernetes minors upstream supports. The profile is values.nix.
# `releases` is keyed by chart version (the chart and the app share it),
# `default` names the newest; the flat attributes are the default release.
let
  releases."1.39.3" = import ./releases/1.39.3.nix;
  default = "1.39.3";
in
  {
    inherit releases default;
    chartVersion = default;

    # Kubernetes minors the latest release supports (upstream
    # docs/reference/version-policy.md at v1.39.3: 1.34 to 1.37).
    # lib.versions.componentSupport reads this list (SPEC D34).
    k8sMinors = ["1.34" "1.35" "1.36" "1.37"];
  }
  // releases.${default}
