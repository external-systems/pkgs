# TopoLVM component: the pinned chart with lvmd on the host
# (pkgs/topolvm/values.nix) as committed manifests, plus its airgap
# image. Two features, so four variants per release: `scheduler`
# (topolvm-scheduler and the pod webhook, TLS from the consumer) and
# `snapshots` (the csi-snapshotter sidecar). The LogicalVolume CRD is
# part of every manifest: the chart keeps it under templates/, not
# crds/. The host's lvmd is packages.lvmd.
let
  values = import ../../pkgs/topolvm/values.nix {
    images.topolvm = {};
    placeholders = {};
    features = {
      scheduler = false;
      snapshots = false;
    };
  };
  namespace = "topolvm-system";
  inherit (values.scheduler.options.listen) port;
  urlPrefix = "http://127.0.0.1:${toString port}";
in
  import ./_chart-component.nix {
    name = "topolvm";
    inherit namespace;
    features = ["scheduler" "snapshots"];
    placeholders = features:
      if features.scheduler
      then {
        # The CA that signed the webhook's serving certificate: one line
        # of base64 of its PEM (MutatingWebhookConfiguration `caBundle`).
        webhookCABundle = "ORG_PKGS_PLACEHOLDER_WEBHOOK_CA_BUNDLE";
        # The Secret (type kubernetes.io/tls) in TopoLVM's namespace with
        # the serving certificate and key.
        webhookSecretName = "ORG_PKGS_PLACEHOLDER_WEBHOOK_SECRET";
      }
      else {};
    renderDefaults.webhookSecretName = "topolvm-mutatingwebhook";
    # base64 of a made-up string, not a certificate
    renderExample.webhookCABundle = "ZXhhbXBsZS1jYS1idW5kbGU=";
    extraLib = {
      # The socket the manifest's node plugin mounts from the host; the
      # consumer's lvmd unit listens there (`socket-name` in lvmd.yaml).
      lvmdSocket = values.node.lvmdSocket;
      inherit (import ../../pkgs/topolvm/versions.nix) appVersion;
      # The CSI driver name: a StorageClass's `provisioner`.
      provisioner = "topolvm.io";
      # The StorageClass parameter that names a device class (thin ones
      # too); without it a class uses lvmd's default device class.
      deviceClassParameter = "topolvm.io/device-class";
      # kube-scheduler's own way to score nodes by free space, with no
      # TopoLVM part: alpha and off from 1.33, beta and on from 1.37.
      storageCapacityScoringGate = "StorageCapacityScoring";
      # What the `scheduler` feature needs from the consumer.
      scheduler = {
        inherit port urlPrefix;
        # The entry for `extenders` of every kube-scheduler's
        # KubeSchedulerConfiguration (kubescheduler.config.k8s.io/v1),
        # as upstream's deploy/scheduler-config/scheduler-config.yaml.
        extender = {
          inherit urlPrefix;
          filterVerb = "predicate";
          prioritizeVerb = "prioritize";
          nodeCacheCapable = false;
          weight = 1;
          managedResources = [
            {
              name = "topolvm.io/capacity";
              ignoredByScheduler = true;
            }
          ];
        };
      };
      # What the webhook's serving certificate must cover, and where it
      # goes: Secret `webhookSecretName` in the namespace, keys below.
      webhook = {
        service = "topolvm-controller";
        dnsNames = [
          "topolvm-controller.${namespace}.svc"
          "topolvm-controller.${namespace}.svc.cluster.local"
        ];
        secretType = "kubernetes.io/tls";
        secretKeys = ["tls.crt" "tls.key"];
        # A namespace with this label is never sent to the webhook.
        ignoreLabel."topolvm.io/webhook" = "ignore";
      };
    };
  }
