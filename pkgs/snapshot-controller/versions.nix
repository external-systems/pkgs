# kubernetes-csi/external-snapshotter pins: the VolumeSnapshot CRDs and
# the snapshot controller, which TopoLVM's `snapshots` feature and the
# Hetzner CSI driver's snapshots need. RKE2 ships both itself
# (rke2-snapshot-controller); k3s ships neither. `releases` is keyed by
# the release version, `default` names the one whose csi-snapshotter the
# pinned TopoLVM image carries (topolvm versions.mk,
# EXTERNAL_SNAPSHOTTER_VERSION).
let
  releases."8.6.0" = import ./releases/8.6.0.nix;
  default = "8.6.0";
in
  {
    inherit releases default;
  }
  // releases.${default}
