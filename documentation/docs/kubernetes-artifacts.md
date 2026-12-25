# Kubernetes artifacts

pkgs is the artifact authority for what a cluster runs before GitOps
takes over: a pinned chart, a profile, a committed rendered manifest and
the airgap images, per component. A consumer (clanServices) reads the
committed file and the image packages; it never runs helm, so its
evaluation builds nothing.

| Component | Chart (app) | Kubernetes | Namespace | `lib` |
|---|---|---|---|---|
| Cilium | 1.20.5, 1.20.4 | 1.33 to 1.36 | `kube-system` | `lib.cilium` |
| TopoLVM, lvmd on the host | 17.4.0 (0.43.0) | 1.34 to 1.36 | `topolvm-system` | `lib.topolvm` |
| hcloud-cloud-controller-manager | 1.39.3 | 1.34 to 1.37 | `kube-system` | `lib.hcloud-ccm` |
| hcloud-csi-driver | 2.25.0 | 1.34 to 1.37 | `kube-system` | `lib.hcloud-csi` |
| lvmd (package) | 0.43.0 | | the host | `packages.lvmd` |
| Snapshot controller and CRDs | external-snapshotter 8.6.0 | no row | `kube-system` | `lib.snapshot-controller` |
| cert-manager, with its CRDs and the Gateway API on (tests and demos; production installs it by GitOps) | 1.22.0 | no row | `cert-manager` | `lib.cert-manager` |

Cilium is described in the repository README. This page covers the
others. They are optional parts of a cluster: pkgs ships them, the
consumer decides per cluster whether to apply them.

## What each component has

| | Where |
|---|---|
| Pins: chart URL and hash, images, supported Kubernetes minors | `pkgs/<name>/versions.nix`, `pkgs/<name>/releases/<version>.nix` |
| The profile (the helm values) | `pkgs/<name>/values.nix` |
| Per-cluster facts as sentinels | `pkgs/<name>/placeholders.nix` |
| The committed manifest | `manifests/<name>/<version>.yaml` |
| The wiring, one file for all | `flake-parts/components/_chart-component.nix` |

Outputs, for `<name>` in `topolvm`, `hcloud-ccm`, `hcloud-csi`,
`snapshot-controller`, `cert-manager`. The
suffix `<v>` is the chart version with underscores (`17_4_0`); the name
without a suffix is the default release.

| Output | What |
|---|---|
| `packages.<system>.manifest-<name>[-<v>]` | a fresh render (what `update-manifests` commits) |
| `packages.<system>.image-<name>-<image>[-<v>]` | one image as a docker-archive tarball, amd64 or arm64 by system |
| `packages.<system>.<name>-airgap-images[-<v>]` | a directory of all of them |
| `checks.<system>.manifest-<name>-freshness-<v>` | the committed manifest equals a fresh render |
| `checks.<system>.<name>-airgap-completeness-<v>` | the manifest's images are digest-pinned and are exactly the pinned set |
| `checks.<system>.<name>-placeholders-<v>` | the manifest holds exactly the declared sentinels; a render leaves none |
| `lib.<name>.default`, `.versions`, `.namespace` | the default chart version, all shipped, the namespace of the render |
| `lib.<name>.manifest`, `.imagePackageNames`, `.airgapPackageName` | the default release |
| `lib.<name>.release "<version>"` | `{ version, manifest, imagePackageNames, airgapPackageName, render }` of one release |
| `checks.<system>.hcloud-ccm-contract-<v>` | the manifest holds the contract flags: the controller allow-list, once, with routes and host network |
| `lib.versions.componentSupport.<name>` | the Kubernetes minors upstream supports |
| `lib.versions.supports "<name>" "<minor>"` | whether the component lists that minor |

These three are optional, so their minors never narrow
`lib.versions.supportedMinors` or `defaultMinor` (those follow the
always-on components, `lib.versions.alwaysOnComponents`: Cilium). A
consumer refuses a minor for a cluster that enables a component when
`lib.versions.supports` says false: TopoLVM 0.43 on 1.37, for example.

The manifests are rewritten in block style (`renderChart`'s
`blockStyle`): no flow collections such as `verbs: ["get", "list"]`,
which these charts copy from upstream RBAC files. The build compares
the result with helm's output as data and fails when they differ. No
manifest creates its namespace or a Secret.

## Features: variants of one release

A feature is a part of a chart one cluster wants and another does not.
Helm changes lines inside shared objects for it (a flag of the
controller, a mounted Secret), so nothing can be cut out of one file:
every combination is rendered and committed as its own variant, with
its own package and its own checks.

| TopoLVM variant | File | Package |
|---|---|---|
| none | `manifests/topolvm/17.4.0.yaml` | `manifest-topolvm` |
| `scheduler` | `17.4.0-scheduler.yaml` | `manifest-topolvm-scheduler` |
| `snapshots` | `17.4.0-snapshots.yaml` | `manifest-topolvm-snapshots` |
| both | `17.4.0-scheduler-snapshots.yaml` | `manifest-topolvm-scheduler-snapshots` |

The checks carry the variant in their name
(`manifest-topolvm-scheduler-freshness-17_4_0`). The consumer never
names a file: `lib.topolvm.render { scheduler = true; }` picks it.
`lib.topolvm.features` lists the names; `lib.topolvm.manifest` is the
plain variant.

## Per-cluster facts: placeholders and `render`

A chart writes some facts of one cluster into the manifest: the pod
range, a network name, a Secret name. The profile renders each as a
sentinel (`ORG_PKGS_PLACEHOLDER_...`), never as a default that looks
real. `lib.<name>.render { ... }` returns the manifest text with every
sentinel replaced. It reads the committed file, so it builds nothing. A
manifest applied without `render` does not start; it never runs with
another cluster's value.

```nix
inputs.org-pkgs.lib.hcloud-ccm.render {
  clusterCIDR = "10.244.0.0/16";   # the cluster's IPv4 pod range
  network = "example-network";     # the Hetzner network, name or id
  apiServerHost = "192.0.2.10";    # reachable without the CNI
  # apiServerPort = 6443;          # default
  # tokenSecretName = "hcloud";    # default
}
```

- A missing or unknown argument throws, and so does a value with
  characters outside letters, digits and `. _ : / , -`.
- A sentinel that is a whole value becomes a quoted string (a port stays
  a string, as an env value must); inside a longer string it becomes the
  bare value.
- `lib.<name>.placeholders` is the map from argument to sentinel, for a
  consumer that patches its own parsed tree instead; `renderDefaults`
  holds the defaults.
- Everything else one cluster changes (replicas, more env, tolerations)
  is a patch on the consumer's side, as with Cilium.

## TopoLVM with lvmd on the host

Profile (`pkgs/topolvm/values.nix`), keys of chart 17.4.0:

| Value | Why |
|---|---|
| `lvmd.managed: false`, `node.lvmdEmbedded: false` | no lvmd pod and no lvmd ConfigMap: the host runs lvmd |
| `node.lvmdSocket: /run/topolvm/lvmd.sock` | the host's socket; the chart mounts its directory from the host (`lib.topolvm.lvmdSocket`) |
| `controller.storageCapacityTracking.enabled: true` | capacity tracking places pods, in every variant |
| `cert-manager.enabled: false`, `webhook.certManager: false` | no cert-manager, ever |
| `controller.replicaCount: 1`, no PodDisruptionBudget | the chart's two replicas have a required anti-affinity per host; a larger cluster patches its count |
| one StorageClass `topolvm-provisioner` (xfs, `WaitForFirstConsumer`, expansion, lvmd's default device class), not the default class | which class is the default is the cluster's choice |

Nothing of TopoLVM is shut off for good. Two features, each off unless
the consumer asks:

| `render` argument | What it adds | What the consumer must add |
|---|---|---|
| `scheduler = true` | topolvm-scheduler (a DaemonSet on the control plane nodes, host network, `localhost:9251`, every taint tolerated) and the pod mutating webhook (`--cert-dir=/certs` on the controller, a `MutatingWebhookConfiguration` with `failurePolicy: Fail`) | the webhook's TLS and the kube-scheduler config, below |
| `snapshots = true` | the csi-snapshotter sidecar in the controller | the VolumeSnapshot CRDs and the snapshot controller (below), a `VolumeSnapshotClass` with driver `topolvm.io`, and thin device classes: TopoLVM snapshots thin volumes only |

Always possible, with no feature:

- **Thin provisioning**: a device class of `type: thin` in the host's
  `lvmd.yaml`, and a StorageClass with the parameter
  `topolvm.io/device-class` (`lib.topolvm.deviceClassParameter`). The
  consumer renders that StorageClass.
- **Volume expansion**: the class allows it; the resizer sidecar is
  always there.
- **Scoring nodes by free space without TopoLVM's scheduler**:
  kube-scheduler's feature gate `StorageCapacityScoring`
  (`lib.topolvm.storageCapacityScoringGate`). It is alpha and off from
  Kubernetes 1.33 to 1.36, beta and on from 1.37 (`kube_features.go` of
  v1.37.0). On 1.36 and older the consumer passes
  `--feature-gates=StorageCapacityScoring=true` to kube-scheduler.

### The `scheduler` feature

```nix
inputs.org-pkgs.lib.topolvm.render {
  scheduler = true;
  webhookCABundle = "<base64 of the CA's PEM, one line>";
  # webhookSecretName = "topolvm-mutatingwebhook";   # default
  # snapshots = true;
}
```

The consumer supplies:

- **The webhook's TLS** (clanServices: clan vars). A CA and a serving
  certificate for the names in `lib.topolvm.webhook.dnsNames`
  (`topolvm-controller.topolvm-system.svc` and its `.cluster.local`
  form), in a Secret of type `kubernetes.io/tls` named
  `webhookSecretName` in `topolvm-system`, keys `tls.crt` and `tls.key`.
  The CA goes into `webhookCABundle`. These are the chart's own keys for
  it: `webhook.certManager: false`, `webhook.secretName`,
  `webhook.caBundle`.
- **The kube-scheduler config**: every kube-scheduler gets
  `lib.topolvm.scheduler.extender` in the `extenders` list of its
  `KubeSchedulerConfiguration` (`kubescheduler.config.k8s.io/v1`). It
  points at `http://127.0.0.1:9251` (`lib.topolvm.scheduler.urlPrefix`,
  `.port`): the extender on the same node.
    - k3s: kube-scheduler runs inside the k3s server process, on the
      host: write the config file on every server and pass
      `--kube-scheduler-arg=config=<file>`.
    - RKE2: kube-scheduler is a static pod on the host network: the same
      argument (`kube-scheduler-arg`), and the file must be visible in
      the pod (`kube-scheduler-extra-mount`).
    - A config file replaces kube-scheduler's flags for the fields it
      holds: keep the distro's `clientConnection.kubeconfig` and leader
      election in it.
- The webhook never sees pods in `kube-system` and `topolvm-system`
  (the chart's `ignoreNamespaces`), nor a namespace labelled
  `topolvm.io/webhook: ignore` (`lib.topolvm.webhook.ignoreLabel`). In
  every other namespace no pod is created while the controller is down.

The `LogicalVolume` CRD is in the manifest: the chart keeps it under
`templates/`, not `crds/`, so `lib.chartCrds` has nothing to extract.
The one image `topolvm-with-sidecar` holds the controller, the node
plugin and every CSI sidecar.

In every variant the consumer supplies:

- the namespace `lib.topolvm.namespace`, with Pod Security level
  `privileged` (the node plugin is privileged);
- lvmd on every node that has the volume group (below);
- tolerations for the node plugin if tainted nodes hold volumes (the
  chart sets none).

### `packages.lvmd`

`pkgs.lvmd` (`overlays.kubernetes`, `overlays.default`) is `./cmd/lvmd`
of topolvm/topolvm, built alone as upstream's Makefile does (static, CGO
off), for `x86_64-linux` and `aarch64-linux`. `checks.lvmd-version` runs
it and holds its version to the chart's app version.

pkgs ships no NixOS module: the unit is the consumer's. Upstream's
(`deploy/systemd/lvmd.service`) comes down to:

```ini
[Unit]
Wants=lvm2-monitor.service
After=lvm2-monitor.service

[Service]
Type=simple
Restart=on-failure
RestartForceExitStatus=SIGPIPE
ExecStartPre=mkdir -p /run/topolvm
ExecStart=lvmd

[Install]
WantedBy=multi-user.target
```

- It runs as root. `--config` defaults to `/etc/topolvm/lvmd.yaml`;
  `--metrics-bind-address` defaults to `:8080` (empty: no metrics).
- The config names `socket-name` (default `/run/topolvm/lvmd.sock`) and
  the `device-classes`. lvmd exits when a configured volume group or
  thin pool is missing.
- On a host, set `lvm-command-prefix` to the lvm binary alone (NixOS:
  `["/run/current-system/sw/bin/lvm"]`). The default enters PID 1's
  namespaces with `/usr/bin/nsenter` and runs `/sbin/lvm`: right in a
  pod, wrong on a host.

## Snapshot controller and CRDs

`lib.snapshot-controller`, `manifests/snapshot-controller/8.6.0.yaml`,
`image-snapshot-controller-controller`: the six CRDs (`VolumeSnapshot`,
`VolumeSnapshotClass`, `VolumeSnapshotContent` and the three group
snapshot ones) and the snapshot controller of
kubernetes-csi/external-snapshotter, as upstream ships them (no chart:
plain files, joined in their kustomization order). The version is the
csi-snapshotter's inside the pinned TopoLVM image. One thing is changed:
the controller's image is the release's own, pinned by digest (the
v8.6.0 files still name v8.5.0).

- RKE2 ships both itself (`rke2-snapshot-controller`): apply this
  manifest on k3s only, or turn RKE2's off first. Two controllers must
  not run in one cluster.
- TopoLVM's `snapshots` feature and the Hetzner CSI driver's snapshots
  both need it. The Hetzner chart always runs without a snapshotter
  sidecar: it has none in chart 2.25.0.
- `lib.snapshot-controller.crds` names the three CRDs to wait for.
- No `lib.versions.componentSupport` row: upstream publishes no
  per-release Kubernetes list for it that this repo could copy.

## hcloud-cloud-controller-manager

Profile (`pkgs/hcloud-ccm/values.nix`), keys of chart 1.39.3:

| Value | Why |
|---|---|
| `networking.enabled: true` | Hetzner private networks: InternalIP from the network, one route per node's pod CIDR. The chart then sets `hostNetwork: true`, `--allocate-node-cidrs=true` and `--cluster-cidr` |
| `args.controllers: "cloud-node-controller,cloud-node-lifecycle-controller,node-route-controller"`, `HCLOUD_LOAD_BALANCERS_ENABLED=false` | an allow-list of exactly these three (`lib.hcloud-ccm.controllers`): the Service controller does not run, and a controller upstream adds later does not start by itself. No Hetzner Load Balancer is ever created. `checks.hcloud-ccm-contract-<v>` pins the rendered flag |
| `HCLOUD_NETWORK_ROUTES_ENABLED=true` | stated, so upstream's default never decides it |
| `KUBERNETES_SERVICE_HOST`, `KUBERNETES_SERVICE_PORT` | the API server by an address that answers before the CNI runs. Without it the controller and the CNI wait for each other: nodes stay tainted `uninitialized` until the controller sees them |
| `additionalTolerations: [{operator: Exists}]` | it starts on nodes that are not ready and not initialised |
| `replicaCount: 1` | no leader election |
| `monitoring.enabled: true`, no PodMonitor | metrics on the node's port 8233 (`lib.hcloud-ccm.metricsPort`) |
| `ROBOT_USER`, `ROBOT_PASSWORD` removed, `robot.enabled: false` | no Robot servers |

Placeholders: `clusterCIDR`, `network`, `apiServerHost`, `apiServerPort`
(default 6443), `tokenSecretName` (default `hcloud`).

The consumer supplies:

- the Secret `tokenSecretName` in `kube-system` with the key `token`
  (`lib.hcloud-ccm.tokenSecretKey`): a Hetzner Cloud API token with read
  and write access;
- kubelets started with `--cloud-provider=external`;
- a CNI that routes pods natively over the network.

`lib.hcloud-ccm.workload` names the Deployment and its container, for a
patch (for example `HCLOUD_INSTANCES_ADDRESS_FAMILY`).

## hcloud-csi-driver

Profile (`pkgs/hcloud-csi/values.nix`), keys of chart `hcloud-csi`
2.25.0: the chart's defaults, plus

| Value | Why |
|---|---|
| every image as `tag@digest` | the chart names tags only |
| `controller.hcloudToken.existingSecret` | the consumer's Secret; the chart renders no token |
| `metrics.enabled: true`, no ServiceMonitor | metrics on port 9189, with the chart's two Services |
| StorageClass `hcloud-volumes`, not the default class | which class is the default is the cluster's choice |

Placeholder: `tokenSecretName` (default `hcloud`, the same Secret as the
cloud controller manager's). `lib.hcloud-csi.provisioner` is
`csi.hetzner.cloud`, `lib.hcloud-csi.storageClass` the class name.

## Bumping a component

1. Look up the new chart: `https://charts.hetzner.cloud/index.yaml`, or
   the `topolvm-chart-v*` releases of topolvm/topolvm. Read its
   `values.yaml` against the profile: a renamed key renders silently as
   the old default.
2. Add `pkgs/<name>/releases/<version>.nix`: `chartUrl`, and `chartHash`
   from `nix store prefetch-file --json <url>`.
3. Fill `images`: the tags from the new chart's `values.yaml` (TopoLVM:
   `image.reference`), each `digest` the multi-arch index digest
   (`nix run nixpkgs#crane -- digest <repo>:<tag>`), each `sha256` a
   fake hash (`lib.fakeHash`).
4. List the release in `pkgs/<name>/versions.nix`, point `default` at it
   and update `k8sMinors` from upstream's support table.
5. `git add -A`, then build
   `.#packages.{x86_64,aarch64}-linux.image-<name>-<image>-<v>` and copy
   each real hash from the error.
6. `nix run .#update-manifests`, read `git diff manifests/`, then
   `check`.
7. TopoLVM only: move `pkgs/snapshot-controller` to the
   `EXTERNAL_SNAPSHOTTER_VERSION` of the new TopoLVM tag's `versions.mk`
   (file hashes with `nix store prefetch-file`), and set `version` in `pkgs/lvmd/package.nix` to the chart's
   app version, with a fake `hash` and `vendorHash`, and build `.#lvmd`
   twice to read them. `checks.lvmd-version` fails until both match.
8. Drop the old release file once no consumer stages from it.
