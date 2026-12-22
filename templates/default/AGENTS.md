# AGENTS.md

CHANGE ME: one paragraph on what this repo is.

## Where things are
CHANGE ME: only what a reader cannot see with `ls`: where this repo's own parts are, what is generated, which doc answers which question. One line each.
- `flake-parts/`: this repo's flake-parts modules, auto-imported (import-tree, no import list). `flake-parts/docs.nix`: `docs.*` settings that differ from the org defaults.
- `vm-tests/`: NixOS VM tests, one per file.
- The standard files (`flake.nix`, `devenv.*`, `documentation/`, `.github/`, `.vscode/`) are the same in every org repo: `references/flake-standard.md` in the external-systems skill. CI changes are pkgs PRs, never made here.

## Tool loop
- The shell is devenv. If `DEVENV_ROOT` is unset, run commands with `devenv shell -- <cmd>`.
- `git add` new files before any `nix` command.
- `fmt`, then `check`. Both must pass before a change is done.
- After `nix flake update org-pkgs`, run `sync-locks` in the same commit.
- VM tests: `vm-test --list`, `vm-test <name>` (local KVM) or `vm-test <name> --remote` (remote builder). Exit code is the result; logs in `.vm-tests/<name>/`.

## Rules
- Load the `nix-style` skill before editing any `.nix` file.
- No dev-only inputs: tooling comes from org-pkgs. A test-only input that must not reach consumers is the rare case for a dev partition (ask first).
- Work on a branch and open a PR. Never push to `main`; the ruleset requires a PR whose head has the status `local / flake-check`.
- The check is local. The `pre-push` hook runs `check` when the commit's tree has no passed one. Push with `push`, never bare `git push`: it posts that status. Never skip a hook (`--no-verify`).
- VM tests run only by hand (`vm-test`), never in `checks`; they stay hermetic (no network, fake secrets built at build time).
- Never commit build output (`result*`, `_site/`, `site/`): docs and slides are built and deployed by CI.
