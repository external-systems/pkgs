# AGENTS.md

external-systems/pkgs (flake input name: `org-pkgs`): the org's artifact
flake and the root of every org repo. It pins the one nixpkgs,
flake-parts and import-tree that all repos follow, and it owns the
packages, overlays, flake modules, the org devenv shell, the repo
template and the reusable CI. Public repo: packaging only. No
inventory, no clan vars, no fleet policy, no secret, no real address.

## Layout
- `flake.nix`: the org's core inputs. Every other repo follows them through `org-pkgs`.
- `flake-parts/`: this flake's own modules, auto-imported (import-tree). `flakeModules.nix` exports the modules consumers import; `overlays.nix`, `packages.nix`, `lib*.nix`, `checks*.nix`, `apps.nix`; `org-standard.nix` holds the fixture checks of the org modules (`checks.terranix-module`, `checks.python-module`); `nixos-cloud-image.nix` builds the org NixOS image.
- `flakeModules/`: what consumers get. `default` brings `treefmt`, `docs`, `vmTests`, `python`, `terranix`, the eval-warning gate and lock sync (`checks.lock-sync`, `apps.sync-locks`); each is also exported alone. `flakeModules/clan.nix` and `flakeModules/infra-clan.nix`: the clan repos' flake side (`clan-cli`, machine checks, an infra clan's inventory from fleet and facts). `flakeModules/terranix/`: fleet and facts schemas, the join, the stack runner (`tofu-stack.sh`), state settings and `providers/` (one org module per provider).
- `devenv/`: the org dev shell consumers import as `org-pkgs/devenv`, plus `devenv/python`, `devenv/terranix` (also `op-bootstrap`) and `devenv/clan` (`clan`, `deploy`, admin key copies). `devenv.nix` and `devenv.yaml` at the root are this repo's own shell.
- `pkgs/<name>/`: package definitions. `overlays/`: `default` composes the rest (`kubernetes`, `ifstate`, `tools`, `odoo`); `overlays/patches/` holds patches.
- `manifests/cilium/`: the committed, rendered Cilium manifest. `images/nixos-cloud/`: the org NixOS cloud image.
- `templates/default/`: the repo template every org repo starts from, including its `AGENTS.md`.
- `vm-tests/`: NixOS VM tests, one per file. Built as `legacyPackages.<system>.vmTests.<name>`, never in `checks`.
- `documentation/docs/`: the docs site. `terranix-design.md` is the design of the terranix standard; `terranix.md` is its reference.
- `.github/workflows/`: this repo's `ci.yml` and the reusable `org-ci.yml` every repo calls. Both run on `main` only and only publish (docs to Pages, the release tag).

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
