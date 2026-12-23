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

Cilium is described in the repository README. This page covers the
other four. They are optional parts of a cluster: pkgs ships them, the
consumer decides per cluster whether to apply them.

## What each component has

| | Where |
|---|---|
| Pins: chart URL and hash, images, supported Kubernetes minors | `pkgs/<name>/versions.nix`, `pkgs/<name>/releases/<version>.nix` |
| The profile (the helm values) | `pkgs/<name>/values.nix` |
| Per-cluster facts as sentinels | `pkgs/<name>/placeholders.nix` |
| The committed manifest | `manifests/<name>/<version>.yaml` |
| The wiring, one file for all three | `flake-parts/components/_chart-component.nix` |

Outputs, for `<name>` in `topolvm`, `hcloud-ccm`, `hcloud-csi`. The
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
| `lib.versions.componentSupport.<name>` | the Kubernetes minors upstream supports |

The manifests are rewritten in block style (`renderChart`'s
`blockStyle`): no flow collections such as `verbs: ["get", "list"]`,
which these charts copy from upstream RBAC files. The build compares
the result with helm's output as data and fails when they differ. No
manifest creates its namespace or a Secret.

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
| `controller.storageCapacityTracking.enabled: true` | capacity tracking places pods |
| `scheduler.enabled: false`, `webhook.podMutatingWebhook.enabled: false`, `cert-manager.enabled: false` | no scheduler extender, so no webhook, no certificate and no cert-manager |
| `controller.replicaCount: 1`, no PodDisruptionBudget | the chart's two replicas have a required anti-affinity per host; a larger cluster patches its count |
| `snapshot.enabled: false` | no csi-snapshotter sidecar: it needs the VolumeSnapshot CRDs, which k3s does not ship |
| one StorageClass `topolvm-provisioner` (xfs, `WaitForFirstConsumer`, expansion, lvmd's default device class), not the default class | which class is the default is the cluster's choice |

The `LogicalVolume` CRD is in the manifest: the chart keeps it under
`templates/`, not `crds/`, so `lib.chartCrds` has nothing to extract.
The one image `topolvm-with-sidecar` holds the controller, the node
plugin and every CSI sidecar.

The consumer supplies:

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

## hcloud-cloud-controller-manager

Profile (`pkgs/hcloud-ccm/values.nix`), keys of chart 1.39.3:

| Value | Why |
|---|---|
| `networking.enabled: true` | Hetzner private networks: InternalIP from the network, one route per node's pod CIDR. The chart then sets `hostNetwork: true`, `--allocate-node-cidrs=true` and `--cluster-cidr` |
| `args.controllers: "*,-service-lb-controller"`, `HCLOUD_LOAD_BALANCERS_ENABLED=false` | cloud-node, cloud-node-lifecycle and node-route run; the Service controller does not. No Hetzner Load Balancer is ever created |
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
7. TopoLVM only: set `version` in `pkgs/lvmd/package.nix` to the chart's
   app version, with a fake `hash` and `vendorHash`, and build `.#lvmd`
   twice to read them. `checks.lvmd-version` fails until both match.
8. Drop the old release file once no consumer stages from it.
