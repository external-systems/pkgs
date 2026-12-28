# AGENTS.md

external-systems/pkgs (flake input name: `org-pkgs`): the org's artifact
flake and the root of every org repo. It pins the one nixpkgs,
flake-parts and import-tree that all repos follow, and it owns the
packages, overlays, flake modules, the org devenv shell, the repo
template and the reusable CI. Public repo: packaging only. No
inventory, no clan vars, no fleet policy, no secret, no real address.

## Where things are
- What consumers import: `flakeModules/` (exported by `flake-parts/flakeModules.nix`; `default` bundles `treefmt`, `docs`, `vmTests`, `python`, `terranix`, the eval-warning gate and lock sync) and `devenv/` (the org shell as `org-pkgs/devenv`, plus `devenv/python`, `devenv/terranix`). The root `devenv.nix` and `devenv.yaml` are this repo's own shell, not the consumers'.
- This flake's own outputs: `flake-parts/` (import-tree, no import list). `org-standard.nix` holds the fixture checks of the org modules (`checks.terranix-module`, `checks.terranix-gates`, `checks.python-module`).
- Terranix: `flakeModules/terranix/` (fleet and facts schemas, the join, the stack runner `tofu-stack.sh` and `tofu-run.sh`, one module per provider in `providers/`). What they do: `documentation/docs/terranix.md`; why: `terranix-design.md`.
- Not here: what a clan repo shares (`clan`, `deploy`, `clan-cli`, the infra clan module). It follows clan-core, which clanServices pins: `flakeModules/` and `devenv/clan/` in external-systems/clanServices.
- Packages: `pkgs/<name>/`. Overlays: `overlays/` (`default` composes the rest; patches in `overlays/patches/`). `manifests/<component>/` is committed, rendered output (Cilium, TopoLVM, the snapshot controller, hcloud-ccm, hcloud-csi: `documentation/docs/kubernetes-artifacts.md`; the Gateway API and Traefik CRDs, with the ingress host packages and `pkgs/ip-sets/`: `ingress-artifacts.md`). The org NixOS image: `images/nixos-cloud/`.
- `templates/default/`: what every new org repo starts from, including its `AGENTS.md`.
- `.github/workflows/org-ci.yml`: the reusable workflow every repo calls. It runs on `main` only and only publishes (docs to Pages, the release tag).
- How each standard works: `documentation/docs/`, one page per standard.

## Consumers
- Every org repo locks this flake. A change here reaches a repo only after its `nix flake update org-pkgs` and `sync-locks`.
- A change to nixpkgs, a flake module, the shell (its hooks, `check`, `push`) or `org-ci.yml` can break every repo. Before merging one, run `check-consumers` (all local clones; `check-consumers <repo>...` for some, `--eval-only` to skip builds): each repo's check runs with this tree as its `org-pkgs`, and each stack's generated config is compared with the repo's lock. Put its output in the PR. Nothing is written to a consumer.
- Merge order: pkgs first, then each consumer bumps its input in its own PR.

## Tool loop
- The shell is devenv. If `DEVENV_ROOT` is unset, run commands with `devenv shell -- <cmd>`.
- `git add -A` before any `nix` command (Nix only sees tracked files).
- `fmt`, then `check`. Both must pass before a change is done.
- The check is local: GitHub Actions runs none. The `pre-push` hook runs `check` when the commit's tree has no passed one. Push with `push`, never bare `git push`: it posts the commit status `local / flake-check` the ruleset requires. Never skip a hook.
- Build what you touched: `nix build .#<package>`.
- `check` runs on every push: nothing in `checks` may build an image or boot a VM. The image's content check is `nix build .#nixos-image-hcloud-check`, by hand.
- VM tests: `vm-test --list`, `vm-test <name>` (local KVM) or `vm-test <name> --remote`. Never in `checks`.
- A terranix module change: `checks.terranix-module` validates the fixture stacks offline. A provider change is proven live from external-systems/infrastructure (its test cycle), before the PR merges.

## Rules
- Load the `nix-style` and `external-systems` skills before editing; the `terranix` skill for `flakeModules/terranix/`.
- Never bump `nixpkgs` casually: it moves the whole org.
- A package nixpkgs ships too old or broken is fixed here, never in a consumer repo: the upstream release when it works, a patch only when it does not.
- A provider without an org module is added here first, then used in a clan repo.
- Keep `documentation/docs/` and `README.md` in step with the code in the same PR. When the terranix design changes, change `terranix-design.md` and mark what is not built with a "Status" line.
- Work on a branch and open a PR. Never push to `main`.
- Never commit build output (`result*`, `_site/`, `site/`).
