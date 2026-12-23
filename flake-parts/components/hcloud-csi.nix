# hcloud-csi-driver component: the pinned chart (pkgs/hcloud-csi/values.nix)
# as a committed manifest, plus its airgap images (the driver and the CSI
# sidecars). The token Secret's name is a placeholder:
# lib.hcloud-csi.render.
import ./_chart-component.nix {
  name = "hcloud-csi";
  namespace = "kube-system";
  placeholders = import ../../pkgs/hcloud-csi/placeholders.nix;
  # Upstream's Secret name; the cloud controller manager's default too.
  renderDefaults.tokenSecretName = "hcloud";
  extraLib = {
    # The key of the token in the Secret `tokenSecretName`.
    tokenSecretKey = "token";
    # The CSI driver name: a StorageClass's `provisioner`.
    provisioner = "csi.hetzner.cloud";
    storageClass = "hcloud-volumes";
  };
}
