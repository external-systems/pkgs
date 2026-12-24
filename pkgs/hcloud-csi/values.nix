# The hcloud-csi-driver profile: Hetzner Cloud Volumes as a CSI driver
# (`csi.hetzner.cloud`), the chart's defaults with every image pinned by
# digest. Rendered into manifests/hcloud-csi/<version>.yaml; keys checked
# against chart hcloud-csi 2.25.0.
{
  images,
  placeholders,
  ...
}: let
  image = name: {
    name = images.${name}.repo;
    tag = images.${name}.pinnedTag;
  };
in {
  controller = {
    image = {
      csiAttacher = image "attacher";
      csiResizer = image "resizer";
      csiProvisioner = image "provisioner";
      livenessProbe = image "livenessprobe";
      hcloudCSIDriver = image "driver";
    };
    # The consumer's Secret; the chart creates none (`hcloudToken.value`
    # stays empty, so no token is ever rendered).
    hcloudToken.existingSecret = {
      name = placeholders.tokenSecretName;
      key = "token";
    };
    # One replica; the location of new volumes comes from the node the
    # controller runs on (`hcloudVolumeDefaultLocation` unset), so it
    # runs on a Hetzner Cloud node.
    replicaCount = 1;
  };

  node.image = {
    csiNodeDriverRegistrar = image "node-driver-registrar";
    livenessProbe = image "livenessprobe";
    hcloudCSIDriver = image "driver";
  };

  # Metrics on (controller and node, port 9189) with their Services; no
  # ServiceMonitor, so no Prometheus Operator CRD is needed.
  metrics = {
    enabled = true;
    serviceMonitor.enabled = false;
  };

  # The class is never the cluster default (the chart's is): which class
  # is the default is the cluster's choice.
  storageClasses = [
    {
      name = "hcloud-volumes";
      defaultStorageClass = false;
      reclaimPolicy = "Delete";
    }
  ];
}
