# Cilium profiles

pkgs ships Cilium as committed, rendered manifests: one per release and
per profile. A profile is a set of chart values. A cluster runs exactly
one profile; the consumer (clanServices) takes the committed manifest
and sets a short list of per-cluster keys on it. The chart is never run
again downstream.

| Profile | For | Values | Manifests |
| --- | --- | --- | --- |
| `fabric` (the default) | A cluster on the routed fabric: pod blocks and LoadBalancer addresses are announced to an FRR on the node | `pkgs/cilium/values.nix` | `manifests/cilium/<version>.yaml` |
| `native` | A native site: the nodes reach each other without a tunnel and without a fabric | `fabric` plus the values in `pkgs/cilium/profiles.nix` | `manifests/cilium-native/<version>.yaml` |

`native` is defined as `fabric` with a few values on top
(`pkgs/cilium/profiles.nix`), so a value that is not named there is the
same in both. One `native` profile serves both site kinds (`lan` and
`hcloud`): what differs between them is a per-cluster key.

## Accessors

Every accessor that existed before the second profile means `fabric`
and is unchanged.

| Accessor | Meaning |
| --- | --- |
| `lib.cilium.manifest`, `.release "<version>"`, `.imagePackageNames` | The `fabric` profile, as before |
| `lib.cilium.default`, `.versions`, `.staticPolicyPath`, `.ipMasqConfigMap` | The same for every profile |
| `lib.cilium.defaultProfile` | `"fabric"` |
| `lib.cilium.profiles.<name>.values` | The chart values the profile's manifests are rendered from |
| `lib.cilium.profiles.<name>.manifest` | The committed manifest of the default release |
| `lib.cilium.profiles.<name>.release "<version>"` | `{ version, manifest, imagePackageNames, airgapPackageName }`, the shape of `lib.cilium.release` |

- `lib.cilium.profiles.fabric` is the same as the flat accessors.
- Packages: `manifest-cilium-native-<version>` and `manifest-cilium-native`
  (the default release). `nix run .#update-manifests` renders every
  profile.
- Images: a release has one image set, whatever the profile. The
  `image-cilium-*` and `cilium-airgap-images-*` packages have no profile
  in their name, and `profiles.native.release` names the same packages
  as `release`.

## What differs

Chart values, and the key each one writes into the `cilium-config`
ConfigMap. Checked against the charts of 1.20.4 and 1.20.5.

| Chart value | `cilium-config` key | `fabric` | `native` | Why |
| --- | --- | --- | --- | --- |
| `ipam.mode` | `ipam` | `multi-pool` | `kubernetes` | A node's pod blocks are the `spec.podCIDRs` of its Node object. No fabric announces a pool's blocks, and a provider routes one fixed block per node |
| `k8s.requireIPv4PodCIDR` | `k8s-require-ipv4-pod-cidr` | `false` | `true` | The agent waits for the node's IPv4 block and uses exactly it |
| `k8s.requireIPv6PodCIDR` | `k8s-require-ipv6-pod-cidr` | `false` | `true` | The same for IPv6: both families, always |
| `hostFirewall.enabled` | `enable-host-firewall` | `false` | `true` | Host policies guard the node's own ports on the `devices` links |
| `policyAuditMode` | `policy-audit-mode` | not rendered | `false` | Stated, so a consumer can check it: no agent-wide audit mode (see below) |
| (follows `ipam.mode`) | `auto-create-cilium-pod-ip-pools` | `""` | not rendered | A multi-pool key |

Nothing else differs: every other line of the two manifests of a release
is the same text (`checks.cilium-native-profile-<version>` compares
them). So the `native` profile keeps, unchanged:

- native routing, kube-proxy replacement, netkit, BPF host routing,
  Maglev, socket LB, the bandwidth manager;
- LB-IPAM only (no Node IPAM) and the BGP control plane: LoadBalancer
  addresses are still announced by Cilium. Pod blocks are not: the
  consumer renders no pod advertisement in a native site;
- BPF masquerade for both families with the ip-masq-agent ConfigMap;
- Hubble, Relay, the UI, the ClusterMesh API server, the policy
  directory, metrics, resources.

## What the consumer sets per cluster

The keys of both profiles, as before: the cluster name and id, the API
server's host and port, `devices`, `direct-routing-device`,
`nodeport-addresses`, `mtu`, `ipv4-native-routing-cidr`,
`ipv6-native-routing-cidr`, the operator's replicas,
`max-connected-clusters`, and the ConfigMap `kube-system/ip-masq-agent`.

A native site adds these `cilium-config` keys. The manifest ships the
value of the first column; a consumer changes it per site kind.

| Key | Shipped | Site kind `lan` | Site kind `hcloud` | Why |
| --- | --- | --- | --- | --- |
| `auto-direct-node-routes` | `false` | `true` | `false` | On one L2 every node installs a route to each other node's block. In a cloud network the nodes are not neighbours for a pod block: the provider's routes carry the IPv4 blocks and its routing of each node's own prefix carries the IPv6 blocks. With `true` there, the agent would try to install routes through a gateway and fail |
| `enable-ipv6-masquerade` | `true` | `true` | `false` | A LAN's IPv6 pods are a private range, hidden behind the node on the way out. A cloud node's IPv6 pods are public addresses of the node's own prefix: they must leave unchanged |
| `direct-routing-skip-unreachable` | `false` | `false` | `false` | `true` only on a LAN with two subnets, where another thing (BGP) routes between them |

More that is the consumer's in a native site:

- **Who writes `spec.podCIDRs`.** The agent does not start until its
  Node has one IPv4 and one IPv6 block. Kubernetes' allocator writes
  them, or the node writes its own (a kubelet identity may, once). The
  annotation `network.cilium.io/ipv6-pod-cidr` beside an allocator's
  IPv4 block does not work with these values: the agent waits forever.
- **`devices` decides what the host firewall guards.** A host policy is
  enforced on the `devices` links and on no other link. A link that is
  no Cilium device needs another gate.
- **Host policies.** The profile ships none. With the host firewall on
  and no policy that selects a node, the node allows everything, as
  before. The consumer supplies `CiliumClusterwideNetworkPolicy`
  objects with a `nodeSelector`, through the API or as files in
  `lib.cilium.staticPolicyPath`.
- **IPv4 masquerade** stays on in both site kinds. The ranges a pod
  reaches with its own address are the consumer's `nonMasqueradeCIDRs`.
- **BGP resources.** The consumer renders them. In a native site they
  announce LoadBalancer addresses only.
- **The cloud controller** (site kind `hcloud`, kubelet with an
  external cloud provider). The shipped manifests need nothing more:
  the agent and Envoy tolerate every taint, the operator tolerates
  `node.cloudprovider.kubernetes.io/uninitialized` and
  `node.kubernetes.io/not-ready` and runs on the host network, and all
  of them reach the API server at the address the consumer sets (the
  per-cluster host and port), not through a Service. The cloud
  controller needs the same three things on its side, or it and Cilium
  wait for each other.

## Auditing host policies

What Cilium 1.20 offers (docs.cilium.io v1.20, "Host firewall" and
"Creating policies from verdicts"):

| Mechanism | Scope | Lasts | Use |
| --- | --- | --- | --- |
| `policy-audit-mode: "true"` in `cilium-config` (chart value `policyAuditMode`) | The whole agent: **no policy is enforced on the node**, for pods and the host alike | Until the key changes and the agents restart | Never in a cluster that relies on a policy. Upstream: not recommended for production |
| `cilium-dbg endpoint config <id> PolicyAuditMode=Enabled` on the host endpoint | One endpoint: the node's host. Pod policies stay enforced | Until the agent restarts. **After a restart the agent enforces the host policies at once** | The audit phase of a host policy |

- The host endpoint is the one with the label `reserved:host`:
  `cilium-dbg endpoint get -l reserved:host -o 'jsonpath={$[0].id}'`,
  run in the agent's container.
- An audited packet is not dropped. It shows as `action audit` in
  `cilium-dbg monitor -t policy-verdict --related-to <id>` and as
  `AUDITED` in `hubble observe -t policy-verdict`. An allowed one shows
  `action allow`. The endpoint list shows `Disabled (Audit)`.
- Audit covers layers 3 and 4 only.
- There is no audit switch on a policy object, and none that survives a
  restart per endpoint.

What the profile fixes and what it leaves:

- Fixed: `enable-host-firewall: "true"` and `policy-audit-mode: "false"`.
  The agent-wide mode would also stop the policies that guard pods, so
  the profile promises it is off and a consumer can assert that.
- Left to the consumer: the policies, and the audit phase. Since the
  per-endpoint mode is lost at every agent restart, a consumer that
  wants a lasting audit phase sets it again after each start of the
  agent on each node (a unit on the node, or a step after the agent is
  ready), and removes that step to enforce. Between the agent's start
  and that step the policies are enforced: a short window, and the
  reason the first host policies should let in what the node's other
  gate lets in.
- A cluster that has no host policy yet needs no audit mode: nothing is
  denied until a policy selects the node.

## Checks

| Check | Proves |
| --- | --- |
| `manifest-cilium-freshness-<version>`, `manifest-cilium-native-freshness-<version>` | The committed manifest is a fresh render of the pinned chart and the profile, byte for byte |
| `cilium-airgap-completeness-<version>`, `cilium-native-airgap-completeness-<version>` | Every image reference of the manifest has a digest and is in the release's pinned set, and the reverse. Both compare with the same list: the two profiles reference the same images |
| `cilium-native-profile-<version>` | The native promises on the rendered `cilium-config` (below), the exact list of keys that differ from `fabric`, and that nothing outside `cilium-config` differs |
| `manifests-configmap-strings` | Every ConfigMap value in every committed manifest is a string |

The native promises: `routing-mode: native`, `ipam: kubernetes`, both
`k8s-require-ipv*-pod-cidr` on, `enable-ipv4` and `enable-ipv6` on,
`enable-host-firewall` on, `policy-audit-mode` off,
`kube-proxy-replacement` on, `enable-bgp-control-plane` on,
`enable-lb-ipam` on with `default-lb-service-ipam: lbipam`, no
`enable-node-ipam`, `datapath-mode: netkit`, BPF masquerade and the
ip-masq-agent on, and the shipped values of the per-site keys above.
With `routing-mode: native` the agent builds no tunnel; the chart still
writes `tunnel-protocol`, which is unused.

## Not proven here

pkgs renders and compares; it boots no cluster. A VM probe in
clanServices ran the 1.20.5 `fabric` manifest switched by hand to
Kubernetes IPAM with both families required and direct node routes.
Still to prove in a consumer's VM suite or in the field:

- the host firewall beside netkit and BPF host routing, with real host
  policies;
- the ip-masq-agent in Kubernetes IPAM mode (the probe ran without it);
- `enable-ipv6-masquerade: "false"` with BPF masquerade on;
- a provider's routes in place of direct node routes.

## Adding a profile or a value

- A value both profiles share: `pkgs/cilium/values.nix`.
- A value of native sites only: `pkgs/cilium/profiles.nix`, then the
  list `nativeDiffers` and, for a promise, `nativePromises` in
  `flake-parts/components/cilium.nix`, and the tables above.
- A new profile: one more attribute in `profiles.nix`. Its manifests,
  packages, freshness and airgap checks and its `lib.cilium.profiles`
  entry follow from the name.
- Then `git add -A`, `nix run .#update-manifests`, `git add -A`,
  `check`.
