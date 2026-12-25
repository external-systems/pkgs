# external-systems pkgs

[![ci](https://img.shields.io/github/actions/workflow/status/external-systems/pkgs/ci.yml?branch=main&label=ci&logo=github)](https://github.com/external-systems/pkgs/actions/workflows/ci.yml)
[![release](https://img.shields.io/github/v/release/external-systems/pkgs?label=release&color=d97757)](https://github.com/external-systems/pkgs/releases/latest)
[![docs](https://img.shields.io/website?url=https%3A%2F%2Fpkgs.external.systems%2F&label=docs&up_message=online&down_message=offline)](https://pkgs.external.systems/)
[![license](https://img.shields.io/github/license/external-systems/pkgs)](https://github.com/external-systems/pkgs/blob/main/LICENSE)
[![built with Nix](https://img.shields.io/badge/built_with-Nix-5277C3?logo=nixos&logoColor=white)](https://nixos.org)

The organization's artifact flake: pinned, source-built packages and source
materials (charts, images, rendered manifests) for downstream flakes, plus
the shared pieces every external-systems repo builds on.

- **Packages, overlays, `lib`**: see the repository README for the version
  matrix, committed manifests and update apps.
- **Kubernetes artifacts**: TopoLVM with lvmd on the host, the snapshot
  controller, Hetzner's cloud controller manager and CSI driver, each as a pinned chart, a
  committed manifest and airgap images. See
  [Kubernetes artifacts](kubernetes-artifacts.md).
- **Ingress artifacts**: Traefik and its CrowdSec plugin for entry
  machines, the Gateway API and Traefik CRDs, the CDN's ranges. See
  [Ingress artifacts](ingress-artifacts.md).
- **Org flake standard**: the flake modules, devenv shell and template every
  repo uses. See [Org flake standard](flake-standard.md).
- **CI**: checks run locally (the `pre-push` hook and `push`); the
  reusable GitHub workflow every repo calls only publishes, on `main`
  (docs deploy and tagged releases). See [CI](ci.md).

<iframe src="slides/index.html" title="Slide deck"
  style="width: 100%; aspect-ratio: 16 / 9; border: 0;"
  allowfullscreen></iframe>
