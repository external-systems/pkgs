# TopoLVM component pins: the chart, its one image and the Kubernetes
# minors upstream supports. The profile is values.nix (lvmd on the host).
# `releases` is keyed by chart version, `default` names the newest; the
# flat attributes are the default release. pkgs/lvmd builds the host's
# lvmd from the same app version (checks.lvmd-version keeps them equal).
let
  releases."17.4.0" = import ./releases/17.4.0.nix;
  default = "17.4.0";
in
  {
    inherit releases default;
    chartVersion = default;

    # Kubernetes minors TopoLVM 0.43 supports (its README, "Supported
    # environments": 1.36, 1.35, 1.34). lib.versions.componentSupport
    # reads this list (SPEC D34).
    k8sMinors = ["1.34" "1.35" "1.36"];
  }
  // releases.${default}
