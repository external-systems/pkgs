# pkgs

[![ci](https://img.shields.io/github/actions/workflow/status/external-systems/pkgs/ci.yml?branch=main&label=ci&logo=github)](https://github.com/external-systems/pkgs/actions/workflows/ci.yml)
[![release](https://img.shields.io/github/v/release/external-systems/pkgs?label=release&color=d97757)](https://github.com/external-systems/pkgs/releases/latest)
[![docs](https://img.shields.io/website?url=https%3A%2F%2Fpkgs.external.systems%2F&label=docs&up_message=online&down_message=offline)](https://pkgs.external.systems/)
[![license](https://img.shields.io/github/license/external-systems/pkgs)](https://github.com/external-systems/pkgs/blob/main/LICENSE)
[![built with Nix](https://img.shields.io/badge/built_with-Nix-5277C3?logo=nixos&logoColor=white)](https://nixos.org)

External Systems' artifact flake: pinned, source-built packages and source
materials (charts, images, rendered manifests) for downstream flakes —
primarily [external-systems/clanServices](../clanServices) — to consume via a
locked flake input. This repo contains packaging only: no inventory, no clan
vars, no fleet policy.

The consuming contract is defined by clanServices `SPEC.md` (D26 two-layer
rendering, D34 version policy, D40 Cilium lifecycle, D41 Node IPAM, §8 phase
2). Scope after the round-13 narrowing: **only** the distro runtimes (last 3
Kubernetes minors per distro), the IfState package overlay, the Cilium chart +
committed inflated manifest + airgap image set, the CoreDNS image (D46 uniform
clan-rendered CoreDNS), and the go-httpbin test fixture. Since 2026-12-23
(owner) also three optional cluster parts in the same shape, TopoLVM with
lvmd on the host (and the `lvmd` package), hcloud-cloud-controller-manager
and hcloud-csi-driver: see "Storage and Hetzner Cloud components" below. Everything day-2
(Envoy Gateway, cert-manager, Flux, external-dns, Multus, Sealed Secrets) is
GitOps-owned (SPEC §3.3) and no longer carried here.

Outside that contract, the repo also builds the workstation and agent tooling
the fleet flakes (external-systems/home) used to build themselves: the
`overlays.tools` packages.

## CI

The check is local: the org shell's `pre-push` hook runs `check` (`nix
flake check`), and `push` posts the commit status `local / flake-check`
the ruleset requires. `.github/workflows/org-ci.yml` is the org workflow
every repo calls, on `main` only: the docs to Pages and the release tag.
Nothing runs on a pull request. See
[documentation/docs/ci.md](documentation/docs/ci.md).

## Consuming

```nix
# Name the input org-pkgs, never pkgs (pkgs is the nixpkgs package set).
inputs.org-pkgs.url = "github:external-systems/pkgs/<immutable-rev>";
```

- **Packages** — `packages.<system>.<name>` for direct builds on
  `x86_64-linux` and `aarch64-linux`:
  `nix build github:external-systems/pkgs#rke2`
- **Overlays** — `overlays.default` composes the Kubernetes, IfState,
  tools, Odoo, VS Code extension and third-party overlays; `overlays.kubernetes`,
  `overlays.ifstate`, `overlays.ingress`, `overlays.tailnet`, `overlays.tools`, `overlays.odoo`, `overlays.python-apps`,
  `overlays.vscode-extensions`
  (nix-community/nix-vscode-extensions) and `overlays.third-party`
  (`zen-browser` and `moscripts`, taken from their own flakes; with
  nix-vscode-extensions, this flake's only non-core inputs) are also
  exported separately. Applying the default overlay gives you the pinned
  artifacts as `pkgs.rke2` / `pkgs.k3s_1_36` / `pkgs.ifstate`.
  `overlays.ifstate` is the host-networking set: IfState 2.5.4 and two
  dhcpcd attributes. nixpkgs ships dhcpcd 10.3.2, which loses leases
  after a carrier change and has four CVEs. `dhcpcd_latest` is the
  unpatched upstream 10.5.3; clanServices netif runs it. `dhcpcd` stays
  10.3.2 with the two upstream lost-lease commits, because 10.5 does
  not start under the NixOS `dhcpcd.service` until nixpkgs#562813
  lands. Both overrides drop out once nixpkgs catches up. A package
  nixpkgs ships too old or broken is fixed here, never in a consumer
  repo: the upstream release when it works, a patch only when it does
  not. The builder
  expressions come from the consumer's nixpkgs: rke2 needs any nixpkgs
  shipping `pkgs/applications/networking/cluster/rke2/builder.nix` and
  `.../k3s/builder.nix` (all version data is pinned locally in
  `pkgs/rke2/versions/` and `pkgs/k3s/versions/`; the k3s tables are
  copied from nixpkgs master, since nixos-unstable lags the upstream
  patch releases). Following this flake's
  `nixpkgs` input is the supported way to keep that contract aligned.
- **Artifact metadata** — `lib.versions.matrix` exposes the full
  last-3-minors matrix per distro (`kubernetes`, `k3s`, `rke2`, commits per
  minor); `lib.versions.kubernetes` / `.k3s` / `.rke2` are latest-minor
  aliases. `lib.cilium.manifest` is the committed base manifest of the
  default Cilium release, `lib.cilium.imagePackageNames` lists its
  per-system tarball outputs, `lib.cilium.versions` lists every shipped
  release, `lib.cilium.staticPolicyPath` is the node directory the agents
  load policy files from, `lib.cilium.ipMasqConfigMap` names the ConfigMap
  with the non-masquerade ranges, and `lib.cilium.release "<version>"` gives one release's
  `manifest`, `imagePackageNames` and `airgapPackageName`. All of these
  mean the default profile, `fabric`; `lib.cilium.profiles.<name>`
  (`fabric`, `native`) gives a profile's `values`, `manifest` and
  `release "<version>"` (see "Cilium profiles" below). And
  `lib.coredns.imageRef` is the digest-pinned CoreDNS reference.
  `lib.topolvm`, `lib.hcloud-ccm` and `lib.hcloud-csi` have the same
  shape (`default`, `versions`, `namespace`, `manifest`,
  `imagePackageNames`, `airgapPackageName`, `release "<version>"`); the
  two Hetzner ones add `render { ... }`, `placeholders` and
  `renderDefaults` for their per-cluster facts.

## Version matrix (SPEC D34)

The last 3 Kubernetes minors per distro, latest patch each, with per-minor
parity enforced by `checks.k8s-version-parity-<minor>`:

| minor | rke2 | k3s |
|---|---|---|
| 1.35 | v1.35.11+rke2r1 (source-built, local table) | v1.35.11+k3s1 (source-built, local table) |
| 1.36 | v1.36.7+rke2r1 (source-built, local table) | v1.36.7+k3s1 (source-built, local table) |
| 1.37 | v1.37.3+rke2r1 (source-built, local table) | v1.37.3+k3s1 (source-built, local table) |

`packages.rke2` / `packages.k3s` alias the latest minor; per-minor attrs are
`rke2_1_35` / `k3s_1_35` / …. Release-tag pins only. rke2 ldflag component
versions come from each tag's own `scripts/version.sh`.

Support window (D34): `lib.versions.componentSupport` lists the
Kubernetes minors each pinned component supports (from its upstream
matrix), `lib.versions.supportedMinors` the packaged minors every
always-on component lists (`lib.versions.alwaysOnComponents`: Cilium),
and `lib.versions.defaultMinor` the newest of them. pkgs packages every
distro minor; the consumer refuses an unlisted one (clanServices does, at
eval). Today Cilium 1.20 lists 1.33 to 1.36, so 1.37 is packaged but not
supported, and the default minor is 1.36. The optional components
(TopoLVM 1.34 to 1.36, the two Hetzner ones 1.34 to 1.37) never narrow
that list: `lib.versions.supports "<component>" "<minor>"` answers for a
cluster that enables one.

## Committed manifests (SPEC D26 layer 1)

The Cilium chart is rendered at **update time** with the canonical
fleet-uniform profile and **committed as source** under `manifests/`.
Consumers read the committed file (`builtins.readFile` / kubenix
`importYAML`); nothing in this repo's outputs requires a build at consumer
eval time — zero IFD downstream. Per-cluster variation is layer 2 (kubenix
module merging in clanServices), never re-run helm values here.

| Component | Artifacts |
|---|---|
| `manifests/cilium/1.20.4.yaml`, `1.20.5.yaml` (default) | Cilium 1.20.4 and 1.20.5, one per shipped release, canonical profile (`pkgs/cilium/values.nix`, the single source of every static value): KPR, native routing, multi-pool IPAM, LB-IPAM only (no Node IPAM), the BGP v2 control plane, auto-direct-node-routes off, Cilium's datapath rules on (`install-iptables-rules`: iptables-nft, needed by KPR, BPF masquerade and the L7 proxy), source ranges on every Service front (`bpf.lbSourceRangeAllTypes`), netkit datapath (kernel >= 6.7), BPF host routing, BPF masquerade (BPF TPROXY off: it does not work with netkit, the L7 proxy uses iptables TPROXY), socket LB, bandwidth manager with BBR (kernel >= 5.18), the BPF ip-masq-agent (ConfigMap `kube-system/ip-masq-agent`, rendered by the consumer), ClusterIPs answer routed outside senders (`bpf.lbExternalClusterIP`), policy files from the node directory `/var/lib/clan-cnp` (`static-cnp-path`; read-only host path of type `Directory`, so an agent does not start on a node without it), Maglev, the CT clock from jiffies (`bpfClockProbe`), per-CPU CT and NAT pools with maps sized from 1 % of memory (`bpf.distributedLRU`, `bpf.mapDynamicSizeRatio`), no XDP acceleration (`loadBalancer.acceleration` disabled), pmtu, dual-stack, the agent and Envoy roll one node at a time, CPU and memory requests for the agent (100m, 512Mi), the operator, the ClusterMesh apiserver, Relay and the UI, Envoy with requests, a memory limit and a 15 s drain, the DNS proxy on port 10094, clustermesh-apiserver without chart-generated certs, Hubble with Relay and UI always on (TLS from the consumer's Secrets `hubble-server-certs`, `hubble-relay-client-certs`, `hubble-relay-server-certs` and `hubble-ui-client-certs`, no chart-generated certs; Relay serves mutual TLS on 443, so a client needs a certificate of the Hubble CA; metrics on 9965 with workload labels only; flows redact URL queries, user info, `Authorization` and `Cookie`), Prometheus metrics on for the agent, the operator and Envoy (ports 9962 to 9964, no ServiceMonitor), Gateway/Ingress, CiliumEnvoyConfig and L7 Service load balancing off (D1) |

| `manifests/cilium-native/1.20.4.yaml`, `1.20.5.yaml` (default) | The same releases in the `native` profile (`pkgs/cilium/profiles.nix`: the canonical profile plus a few values), for a native site: Kubernetes IPAM (`ipam: kubernetes`, a node's pod blocks are its `spec.podCIDRs`, both families required), Cilium's host firewall on (no policy shipped), agent-wide policy audit mode stated off. Everything else is the canonical profile, line for line |

### Cilium profiles

Two profiles, each rendered for every release: `fabric` (the canonical
profile above, the default: every name without a profile means it) and
`native`. `native` is for a cluster whose nodes reach each other without
a tunnel and without the routed fabric: pod blocks come from the Node
objects and are routed by direct node routes on one L2 or by the
provider. The consumer sets per site what the profile leaves open:
`auto-direct-node-routes` and `enable-ipv6-masquerade` beside the usual
per-cluster keys, who writes `spec.podCIDRs`, and the host policies.
`documentation/docs/cilium.md` has the accessors, the table of what
differs and why, the per-cluster keys, and what Cilium offers to audit
host policies. `checks.cilium-native-profile-<version>` pins the native
promises on the rendered ConfigMap and the exact difference to `fabric`;
`checks.cilium-native-airgap-completeness-<version>` proves the images
are the release's.

Several Cilium releases ship side by side so a consumer can stage an
upgrade, and test it, inside one evaluation (`pkgs/cilium/versions.nix`:
`releases` keyed by chart version, `default` the newest; the flat
`chartVersion`, `chartUrl`, `chartHash` and `images` mean the default).
Every release has its own outputs, suffixed with the version
(`manifest-cilium-1_20_5`, `image-cilium-agent-1_20_5`,
`cilium-airgap-images-1_20_5`); the unsuffixed names are the default.
The `native` profile's manifests are `manifest-cilium-native-1_20_5` and
`manifest-cilium-native`; the images are shared.
The committed manifests are regenerated with `nix run .#update-manifests`,
and `checks.manifest-cilium-freshness-<version>` fails when one differs
from a fresh render.
The chart generates no certificates: clustermesh-apiserver TLS auto
generation is off and Hubble is off, so the manifest holds no Secrets and no
private keys and every render is identical. The consumer supplies the four
`clustermesh-apiserver-*-cert` Secrets (clanServices: from clan vars).

## Storage and Hetzner Cloud components

Four optional cluster parts, each built like Cilium: a pinned chart, a
profile, a committed manifest, digest-pinned airgap images for amd64 and
arm64, and the freshness and airgap-completeness checks. The consumer
decides per cluster whether to apply them. Profiles, placeholders, what
the consumer supplies and how to bump each:
[documentation/docs/kubernetes-artifacts.md](documentation/docs/kubernetes-artifacts.md).

| Component | Artifacts |
|---|---|
| TopoLVM chart 17.4.0 (app 0.43.0) | `manifests/topolvm/17.4.0[-scheduler][-snapshots].yaml`, four variants: lvmd on the host (`lvmd.managed: false`, the node plugin on the host socket `/run/topolvm/lvmd.sock`), storage capacity tracking, never cert-manager, one controller replica, the `LogicalVolume` CRD included. Feature `scheduler`: topolvm-scheduler and the pod webhook with the consumer's TLS. Feature `snapshots`: the csi-snapshotter sidecar. `lib.topolvm.render { scheduler ? false; snapshots ? false; webhookCABundle; }` picks the variant. `image-topolvm-topolvm`, `topolvm-airgap-images`. `lib.topolvm` |
| Snapshot controller, external-snapshotter 8.6.0 | `manifests/snapshot-controller/8.6.0.yaml`: the VolumeSnapshot CRDs and the snapshot controller, upstream's files with the image pinned (k3s needs it for snapshots; RKE2 ships its own). `image-snapshot-controller-controller`. `lib.snapshot-controller` |
| `lvmd` 0.43.0 | `packages.<system>.lvmd`, `pkgs.lvmd` (`overlays.kubernetes`): TopoLVM's lvmd alone, for the host's systemd unit (the consumer's). `checks.lvmd-version` holds it to the chart's app version |
| hcloud-cloud-controller-manager 1.39.3 | `manifests/hcloud-ccm/1.39.3.yaml`: private networks on, an allow-list of the node, node-lifecycle and route controllers (no Service controller, no load balancers; `checks.hcloud-ccm-contract-<version>`), host network, every taint tolerated, the API server named. `image-hcloud-ccm-controller`, `hcloud-ccm-airgap-images`. `lib.hcloud-ccm` |
| hcloud-csi-driver 2.25.0 | `manifests/hcloud-csi/2.25.0.yaml`: the chart's defaults, the class `hcloud-volumes` not the default class, metrics on. `image-hcloud-csi-<driver, attacher, resizer, provisioner, livenessprobe, node-driver-registrar>`, `hcloud-csi-airgap-images`. `lib.hcloud-csi` |

Per-cluster facts (the pod range, the Hetzner network, the API server
address, the token Secret's name) are sentinels in the two Hetzner
manifests; `lib.hcloud-ccm.render { clusterCIDR; network; apiServerHost; }`
and `lib.hcloud-csi.render {}` return the text with them replaced, with
no build. `checks.<name>-placeholders-<version>` keeps the sentinels and
the declared placeholders equal.

## Ingress artifacts

For clanServices' planned `ingress` service: Traefik 3.8.3 and the
CrowdSec bouncer plugin (`overlays.ingress`), the Gateway API 1.7.1 and
Traefik CRDs as committed manifests (`lib.gateway-api`,
`lib.traefik-crds`), and Cloudflare's published ranges
(`lib.ipSets.cloudflare`, `nix run .#update-ip-sets`):
[documentation/docs/ingress-artifacts.md](documentation/docs/ingress-artifacts.md).

## Headscale 0.30

`headscale_0_30` (`overlays.tailnet`) is the 0.30 beta, built with the Go
release it needs. It stands beside nixpkgs' `headscale` and never replaces
it: **0.30 migrates the database on its first start, and there is no way
back but a backup.** A machine asks for it by importing
`nixosModules.headscale_0_30`, Headscale's own NixOS module, which checks
the configuration and the policy while the system builds.
`lib.headscaleTestkit.{server,peer}` are its modules for VM tests
(`vm-tests/headscale.nix` uses them).

To bump it: `version`, `hash` and `vendorHash` in
`pkgs/headscale_0_30/source.nix`, the files of `upstream/` beside it
(copies of the release's `nix/`; `checks.headscale-upstream` compares
them), then `nix build .#headscale_0_30` and
`vm-test headscale`.

## Images and airgap

Every container image the committed Cilium manifest references is exported as
a digest-pinned docker-archive tarball (dockerTools.pullImage):
`image-cilium-agent`, `image-cilium-envoy`, `image-cilium-operator`,
`image-cilium-clustermesh-apiserver`, plus the aggregate
`cilium-airgap-images` directory for VM tests to preload. Each supported
system selects its matching amd64 or arm64 image and output hash.
`checks.cilium-airgap-completeness-<version>` enforces that the pinned
set in `pkgs/cilium/releases/<version>.nix` matches that release's
manifest image references exactly.

CoreDNS (SPEC D46): `image-coredns` — the digest-pinned upstream
`registry.k8s.io/coredns/coredns` tarball for the clan-rendered
cluster.local DNS.

Test fixture (SPEC §6): `go-httpbin` (source-built v2.26.0) +
`image-go-httpbin`.

## Updating

```bash
nix run .#update-rke2 -- 1.35   # bump one rke2 minor to its latest patch
                                # (k3s: copy pkgs/k3s/versions/<minor>/ from
                                # nixpkgs master); rke2:
                                # tag, commit, tarball hash, ldflags from the
                                # tag's scripts/version.sh, vendor-hash dance,
                                # verifying build — one atomic table rewrite
nix run .#update-manifests      # re-render the committed manifest from the
                                # current pins; review with git diff
```

Cilium releases: add `pkgs/cilium/releases/<version>.nix` (chart URL and
hash via `nix store prefetch-file --json <url>`; `images = [];`), list it
in `releases` of `pkgs/cilium/versions.nix`, `git add -A`, then build
`.#manifest-cilium-<version_with_underscores>` and copy every
`quay.io/cilium/...` reference of the render into `images` (never by hand:
the envoy tag changes per release). Set each `sha256` to a fake hash and
build `.#packages.{x86_64,aarch64}-linux.image-cilium-<name>-<version>`
to read the real ones. Then `nix run .#update-manifests`: it renders the
release in every profile (`manifests/cilium/` and `manifests/cilium-native/`). Point `default`
at the newest release; drop a release once no consumer stages from it. k3s bumps ride
`nix flake update nixpkgs` — verify the minors' patches still match upstream
latest afterwards, then run `sync-locks` in the same commit so
`devenv.yaml`/`devenv.lock` follow (`checks.lock-sync`
enforces it).

TopoLVM, hcloud-cloud-controller-manager, hcloud-csi-driver and `lvmd`:
the same steps per component, in
[documentation/docs/kubernetes-artifacts.md](documentation/docs/kubernetes-artifacts.md)
("Bumping a component").

## Development

Needs Nix and devenv. The shell is the devenv CLI (`devenv.yaml` imports the
org shell from `./devenv`). pkgs applies its own org standard
(`flake-parts/org-standard.nix`): apps, checks, the formatter, docs and
slides. There is no dev partition and no `dev/flake.lock`.

```bash
devenv allow           # auto-activation (after `devenv hook`)
fmt                    # treefmt: alejandra, deadnix, nixf-diagnose,
                       # shellcheck, sizelint, statix
check                  # nix flake check: treefmt, lock-sync, docs and
                       # slides, per-minor k8s parity, manifest
                       # freshness and airgap completeness per
                       # component, lvmd-version
docs-build             # static docs to ./result-docs (nix build
                       # .#documentation); open index.html from disk
devenv up              # live docs :8981 and slides :8982
```

Entering the shell installs the org git hooks (`fmt` on commit); every
org repo has them, with no opt-out (`checks.git-hooks`). pkgs pins
git-hooks.nix in `flake.lock`; other repos follow it from `devenv.yaml`
(`git-hooks.follows: org-pkgs/git-hooks`). See
`documentation/docs/flake-standard.md` (Git hooks), including worktrees.

`git add` new files before evaluating — Nix reads the git tree. This repo is
the organization's nixpkgs authority: downstream flakes follow `pkgs/nixpkgs`
so routine artifact and nixpkgs updates remain independent of consumer update
lifecycles. Every fetch is a fixed-output derivation from a public URL with a
committed hash; airgap image sets cover the committed Cilium manifest.

## Org flake standard

pkgs also carries what every external-systems repo builds on:
`flakeModules.treefmt`, `flakeModules.docs` (MkDocs site + reveal.js deck),
`flakeModules.vmTests` (NixOS VM tests from `vm-tests/`, the `vm-test` runner),
`flakeModules.default` (all three, plus lock-sync), the org devenv shell (`devenv/`) and `templates.default`. A repo
imports `inputs.org-pkgs.flakeModules.default` and needs no dev inputs of its
own. Start a repo with
`nix flake init -t github:external-systems/pkgs`. The full description is in
the docs site (`documentation/docs/flake-standard.md`) and the `nix-style`
skill (external-systems/skills).

## Tools overlay

`overlays.tools` (also in `overlays.default`, and as `packages.<system>.*`
where the platform is supported) carries the repo-built CLIs and agent
tooling. Each source is pinned in its own `pkgs/<name>/package.nix`, so the
overlay adds no flake input to consumers' locks.

| Package | What |
|---|---|
| `artifacthub-mcp` | MCP server for Artifact Hub (Helm charts) |
| `kubernetes-mcp-server` | MCP server for Kubernetes and OpenShift |
| `longhornctl` | Longhorn CLI (release binary, x86_64) |
| `hcloud-ip` | Hetzner Cloud floating IP CLI (release binary, x86_64) |

`tfctl`, `devenv`, `mcp-nixos` and `github-mcp-server` come straight from
nixpkgs.

## Python apps overlay

`overlays.python-apps` (also in `overlays.default`, and as
`packages.<system>.*` on Linux) builds Python apps with uv2nix from a uv
wrapper project vendored next to each `package.nix`
(`pyproject.toml` pins the app, `uv.lock` pins every dependency), against
the consumer's nixpkgs and `python313`. It closes over this flake's
`uv2nix`, `pyproject-nix` and `pyproject-build-systems` inputs, lazily.

| Package | What |
|---|---|
| `headroom` | headroom-ai, context compression proxy + MCP server for AI agents: upstream's `all` profile (torch, CPU build) |
| `headroom-lean` | headroom's torch-free `lean` profile: `all` minus image, ml, memory, evals and voice |
| `headroom-sandbox` | upstream's deprecated alias of `lean`, kept while modules default to it |

Upgrade: bump the pin in `pkgs/headroom/pyproject.toml`, run `uv lock` in
that directory (`nix shell --inputs-from . nixpkgs#uv nixpkgs#python313`),
then build all three and their `passthru.tests` (`help`, `proxy`).

## Odoo overlay

`overlays.odoo` (also in `overlays.default`, and as `packages.<system>.odoo20`
and `packages.<system>.odoo19`) carries two Odoo packages:

- `odoo20`: Odoo 20.0, built in `pkgs/odoo/odoo20.nix` from Odoo's nightly
  source archive (`https://nightly.odoo.com/20.0/nightly/src/`). nixpkgs
  has no `odoo20` yet. Bump: set `odooRelease` to the newest
  `odoo_20.0.<date>.zip` and update the hash.
- `odoo19`: replaces nixpkgs' `odoo19`, which does not evaluate or build as
  shipped: its `pypdf2` dependency is marked insecure, and its
  `makeWrapperArgs` break the wrapper. The fixed package uses `pypdf` (Odoo
  19 has a backend for it) and passes the wrapper arguments correctly.
  Each fix is documented in `pkgs/odoo/odoo19.nix` and drops once nixpkgs
  carries it.

external-systems/modules `hostSpec.services.odoo` runs it.

## AI coding agents overlay

`overlays.llm-agents` (also in `overlays.default`, and as
`packages.<system>.*`) takes the agents from
[numtide/llm-agents.nix](https://github.com/numtide/llm-agents.nix),
updated daily upstream, built against the org nixpkgs (its
`shared-nixpkgs` overlay). They replace the nixpkgs attributes consumers
already read:

| Package | From llm-agents.nix |
|---|---|
| `claude-code` | `claude-code` |
| `claude-desktop` | `claude-desktop`: Anthropic's official Linux `.deb` in an FHS env, Cowork's OVMF firmware and virtiofsd included (QEMU comes from the host `PATH`) |
| `pi-coding-agent` | `pi` |
| `kimi-code` | `kimi-code` |
| `opencode` | `opencode2` (v2 only), installed as `bin/opencode` |

The full set is `pkgs.llm-agents.<name>`. Update with
`nix flake update llm-agents`. The input follows the org nixpkgs, so
cache.numtide.com only hits when the nixpkgs revisions match.

## VS Code extensions overlay

`overlays.vscode-extensions` (also in `overlays.default`) adds
[nix-community/nix-vscode-extensions](https://github.com/nix-community/nix-vscode-extensions)'
sets: `pkgs.open-vsx`, `pkgs.open-vsx-release`, `pkgs.vscode-marketplace`
and `pkgs.vscode-marketplace-release`, every extension on Open VSX and the
VS Code Marketplace as `<set>.<publisher>.<name>` (lowercase). The
`-release` sets skip pre-releases. Upstream re-indexes daily;
`nix flake update nix-vscode-extensions` moves every extension to its
latest version. The input is lazy: a consumer that never reads these
attributes never fetches it. external-systems/modules
`homeModules.vscodium` takes its extensions from here.

