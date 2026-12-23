# TopoLVM component: the pinned chart with lvmd on the host
# (pkgs/topolvm/values.nix) as a committed manifest, plus its airgap
# image. The LogicalVolume CRD is part of the manifest: the chart keeps it
# under templates/, not crds/. The host's lvmd is packages.lvmd.
import ./_chart-component.nix {
  name = "topolvm";
  namespace = "topolvm-system";
  extraLib = {
    # The socket the manifest's node plugin mounts from the host; the
    # consumer's lvmd unit listens there (`socket-name` in lvmd.yaml).
    lvmdSocket = (import ../../pkgs/topolvm/values.nix {images.topolvm = {};}).node.lvmdSocket;
    inherit (import ../../pkgs/topolvm/versions.nix) appVersion;
    # The CSI driver name: a StorageClass's `provisioner`.
    provisioner = "topolvm.io";
  };
}
