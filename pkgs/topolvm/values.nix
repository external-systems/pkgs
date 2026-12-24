# The TopoLVM profile: lvmd runs on the HOST as a systemd service (the
# consumer's unit, from packages.lvmd), not as a pod. One pod fewer per
# node, and no privileged hostPID lvmd pod. Rendered into
# manifests/topolvm/<version>[-<features>].yaml; keys checked against
# chart 17.4.0.
#
# Nothing of TopoLVM is shut off for good: the two parts a cluster may
# not want are features, each rendered both ways.
# - `scheduler`: topolvm-scheduler (the kube-scheduler extender) and the
#   pod mutating webhook it needs. Off: storage capacity tracking alone
#   places pods (and kube-scheduler's StorageCapacityScoring gate can
#   score nodes by free space, with no TopoLVM part).
# - `snapshots`: the csi-snapshotter sidecar. It needs the VolumeSnapshot
#   CRDs and the snapshot controller (the snapshot-controller component).
# Thin device classes and volume expansion need no value here: device
# classes are the host's lvmd config, and the class allows expansion.
#
# Left to the consumer: the namespace (lib.topolvm.namespace, Pod
# Security level `privileged`: the node plugin is privileged), the lvmd
# unit and its config with the device classes, and what one cluster
# changes on top (controller replicas, tolerations of the node plugin,
# more StorageClasses, one per device class).
{
  images,
  placeholders,
  features,
}: {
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

  # Storage capacity tracking stays on either way (the chart's default).
  # topolvm-scheduler: a DaemonSet on the control plane nodes, on the
  # host network, listening on localhost only: each kube-scheduler asks
  # the one on its own node (lib.topolvm.scheduler.urlPrefix). It runs
  # wherever a kube-scheduler may, so it tolerates every taint.
  scheduler = {
    enabled = features.scheduler;
    type = "daemonset";
    options.listen = {
      host = "localhost";
      port = 9251;
    };
    tolerations = [{operator = "Exists";}];
  };

  # The pod mutating webhook, only with the extender (it adds the
  # `topolvm.io/capacity` resource the extender reads). No cert-manager:
  # the consumer mints the CA and the serving certificate. The controller
  # mounts the consumer's Secret (type kubernetes.io/tls: `tls.crt`,
  # `tls.key`) and the webhook configuration carries the CA bundle.
  # Pods in `kube-system` and in TopoLVM's namespace are never sent to it
  # (the chart's `ignoreNamespaces`), so the cluster starts without it.
  webhook =
    {
      podMutatingWebhook.enabled = features.scheduler;
      certManager = false;
    }
    // (
      if features.scheduler
      then {
        secretName = placeholders.webhookSecretName;
        caBundle = placeholders.webhookCABundle;
      }
      else {}
    );
  cert-manager.enabled = false;

  snapshot.enabled = features.snapshots;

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
