# Ingress artifacts

What clanServices' planned `ingress` service (`specs/ingress.md` there)
runs on an entry machine, applies to the cluster it reads, and admits in
its firewall. pkgs pins these; it ships no module.

| What | Version | Output |
|---|---|---|
| Traefik | 3.8.3 | `pkgs.traefik` (`overlays.ingress`, in `overlays.default`), `packages.<system>.traefik` |
| The CrowdSec bouncer plugin for Traefik | 1.8.5 | `pkgs.traefik-plugin-crowdsec-bouncer` |
| CrowdSec's rules for Traefik, with their data files | a snapshot of 2026-12-25 | `pkgs.crowdsec-rules` |
| CrowdSec, its firewall bouncer, Jool (module and CLI) | the pinned nixpkgs' | `pkgs.crowdsec`, `pkgs.crowdsec-firewall-bouncer`, `linuxPackages.jool`, `pkgs.jool-cli`: no override |
| Gateway API CRDs, standard channel | 1.7.1 | `lib.gateway-api.manifest`, `manifests/gateway-api/1.7.1.yaml` |
| Traefik's CRDs | 3.8.3 | `lib.traefik-crds.manifest`, `manifests/traefik-crds/3.8.3.yaml` |
| Cloudflare's published ranges | a snapshot | `lib.ipSets.cloudflare.{ipv4,ipv6}` |

## Traefik

nixpkgs' package at a newer release. The pinned nixpkgs has 3.8.0; 3.8.1
and 3.8.3 fix seven high-severity advisories, among them
[GHSA-m3gr-xf9r-m4pm](https://github.com/traefik/traefik/security/advisories/GHSA-m3gr-xf9r-m4pm)
(the file provider silently turns client certificates off when a CA file
cannot be read). Drop `pkgs/traefik` when the pinned nixpkgs has 3.8.3 or
newer, and keep the CRDs at the same version: `checks.traefik-version`
compares them.

One patch of ours, `pkgs/traefik/secret-namespaces.patch`. Traefik reads
Secrets in every namespace it watches routes in, so serving routes of the
whole cluster takes a token that reads every Secret. The patch adds
`secretNamespaces` to the providers `kubernetesCRD` and
`kubernetesGateway`: the only namespaces Secrets are read from. Unset,
Traefik is upstream's. A route that names a Secret elsewhere is served
without it, and the log says so. `checks.traefik-secret-namespaces` runs the
providers' Go tests, and `vm-test traefik-secret-namespaces` a real API
server with a token that may read one namespace's Secrets.

## The CrowdSec plugin

Traefik interprets a plugin's Go source. As a local plugin it is read
from `./plugins-local/src/<module>` of the working directory and nothing
is downloaded at start. The package holds that tree:

```nix
experimental.localPlugins.crowdsec.moduleName =
  pkgs.traefik-plugin-crowdsec-bouncer.moduleName;
# the unit: WorkingDirectory = pkgs.traefik-plugin-crowdsec-bouncer
```

`checks.traefik-plugin-crowdsec-bouncer` starts Traefik in the sandbox
with the plugin and a stand-in Local API, and asks as banned and other
clients. Traefik interprets the source: a change that compiled Go takes
may still panic there, so this check decides, not the Go tests.

One patch (`ipv6-network.patch`): the plugin compares single addresses,
and an IPv6 client has a whole /64. A decision for the first address of
a /64 counts for every address in it. The plugin's own Go tests run in
the build.

## CrowdSec's rules

`cscli hub update` and `cscli collections install` download the rules,
and nixpkgs' module does so at every start: an engine that starts
without the network has none. `pkgs.crowdsec-rules` holds the hub's
Traefik collection, every parser, scenario and context it names, and the
lists they read, each from a pinned commit:

| Path | Use |
|---|---|
| `config/` | `parsers/<stage>/`, `scenarios/`, `contexts/`: link them into the engine's configuration directory |
| `data/` | link the files into the engine's `data_dir`, which it also writes to |

They are local items to CrowdSec, so the hub index may be `{}`. The
build fails when a rule reads data from a place that is not pinned.
`checks.crowdsec-rules` starts the engine on them in the sandbox and
replays a scan. New rules arrive by a bump here and a deploy.

## CRDs

Upstream's own files in block style, committed as every other manifest
(`nix run .#update-manifests`, `checks.manifest-<name>-freshness-<v>`).
`lib.<name>.crds` lists the CRDs a consumer waits for; the render fails
when the file holds others. They reference no image, so there are no
airgap outputs. The Gateway API file also holds upstream's
`safe-upgrades` ValidatingAdmissionPolicy and its binding.

Traefik 3.8 is built against Gateway API 1.7.0. The 1.7.1 file differs
from the 1.7.0 one in the `bundle-version` annotation only.

## Range sets

`lib.ipSets.<name>` is `{ ipv4 = [...]; ipv6 = [...]; }`, read from
`pkgs/ip-sets/<name>.json`. Nothing is fetched at run time: a new range
arrives by a bump here and a deploy.

```bash
nix run .#update-ip-sets          # from the repo root
git diff pkgs/ip-sets
```

`checks.ip-sets` refuses an empty family, an address with host bits and
a network wider than a /8.

## Bumping

1. Traefik: `version`, `hash` and `vendorHash` in
   `pkgs/traefik/package.nix`; a release file in
   `pkgs/traefik-crds/releases/` and `default` in its `versions.nix`.
   A patch that no longer applies fails the build: rework it, and run
   `vm-test traefik-secret-namespaces`.
   Read the [migration guide](https://doc.traefik.io/traefik/migrate/v3/).
2. Gateway API: the version the Traefik release supports; a release file
   in `pkgs/gateway-api/releases/` and `default`.
3. The plugin: `version` and `hash`.
   The CrowdSec rules: both `rev` and `hash` pairs together, and the date.
4. `git add -A`, `nix run .#update-manifests`, read `git diff manifests/`,
   then `check`.
