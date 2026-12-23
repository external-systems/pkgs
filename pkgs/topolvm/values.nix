# The TopoLVM profile: lvmd runs on the HOST as a systemd service (the
# consumer's unit, from packages.lvmd), not as a pod. One pod fewer per
# node, and no privileged hostPID lvmd pod. Rendered into
# manifests/topolvm/<version>.yaml; keys checked against chart 17.4.0.
#
# Left to the consumer: the namespace (lib.topolvm.namespace, Pod
# Security level `privileged`: the node plugin is privileged), the lvmd
# unit and its config with the device classes, and what one cluster
# changes on top (controller replicas, tolerations of the node plugin,
# more StorageClasses).
{images, ...}: {
  image = {
    repository = images.topolvm.repo;
    reference = images.topolvm.pinnedTag;
  };

  # No lvmd DaemonSet and no lvmd ConfigMap: the host runs it.
  lvmd.managed = false;
  node = {
    # Not embedded either: topolvm-node only talks to the host's lvmd.
    lvmdEmbedded = false;
    # The host's lvmd socket (lib.topolvm.lvmdSocket). The chart mounts
    # its directory from the host (hostPath, DirectoryOrCreate).
    lvmdSocket = "/run/topolvm/lvmd.sock";
  };

  controller = {
    # Storage capacity tracking places pods (CSIStorageCapacity objects):
    # no scheduler extender, no kube-scheduler config.
    storageCapacityTracking.enabled = true;
    # One replica: the chart's two have a required anti-affinity per
    # host, so the second stays Pending on a one-node cluster. A cluster
    # with more nodes sets its own count (and a PodDisruptionBudget).
    replicaCount = 1;
    podDisruptionBudget.enabled = false;
  };

  # The scheduler extender is off (capacity tracking does its job), and so
  # is the pod mutating webhook it needs: no certificate, no Issuer, no
  # cert-manager.
  scheduler.enabled = false;
  webhook.podMutatingWebhook.enabled = false;
  cert-manager.enabled = false;

  # No csi-snapshotter sidecar: it needs the VolumeSnapshot CRDs and the
  # snapshot controller, which RKE2 ships and k3s does not. Snapshots also
  # work for thin device classes only.
  snapshot.enabled = false;

  # One class on lvmd's default device class (no device-class parameter),
  # never the cluster default: which class is the default is the
  # cluster's choice.
  storageClasses = [
    {
      name = "topolvm-provisioner";
      storageClass = {
        fsType = "xfs";
        isDefaultClass = false;
        volumeBindingMode = "WaitForFirstConsumer";
        allowVolumeExpansion = true;
      };
    }
  ];
}
