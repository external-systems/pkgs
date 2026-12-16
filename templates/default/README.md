# CHANGE ME

[![ci](https://img.shields.io/github/actions/workflow/status/external-systems/CHANGE-ME/ci.yml?branch=main&label=ci&logo=github)](https://github.com/external-systems/CHANGE-ME/actions/workflows/ci.yml)
[![release](https://img.shields.io/github/v/release/external-systems/CHANGE-ME?label=release&color=d97757)](https://github.com/external-systems/CHANGE-ME/releases/latest)
[![docs](https://img.shields.io/website?url=https%3A%2F%2FCHANGE-ME.external.systems%2F&label=docs&up_message=online&down_message=offline)](https://CHANGE-ME.external.systems/)
[![license](https://img.shields.io/github/license/external-systems/CHANGE-ME)](https://github.com/external-systems/CHANGE-ME/blob/main/LICENSE)
[![built with Nix](https://img.shields.io/badge/built_with-Nix-5277C3?logo=nixos&logoColor=white)](https://nixos.org)

One line on what this repo provides.

## Develop

Needs Nix and devenv.

```sh
devenv allow     # auto-activates the shell on cd (after `devenv hook`)
fmt              # format and lint
check            # nix flake check
docs-build       # static docs to ./result-docs; open index.html from disk
devenv up        # live docs on :8981 and slides on :8982
```

Editor: VS Code with the Nix IDE extension uses `.vscode/settings.json`
(nixd hints from this flake's nixpkgs, flake-parts and NixOS options;
alejandra on format). Start it from the devenv shell, or install nixd
yourself, so `nixd` is on PATH.

## CI and branch protection

`.github/workflows/ci.yml` is the org standard: it calls the `org-ci`
reusable workflow in [external-systems/pkgs](https://github.com/external-systems/pkgs)
(see its CI docs page). Pull requests (not drafts) and the merge queue
run `nix flake check`; pushes to main deploy the docs to GitHub Pages and
tag a `<major>.<minor>.<commits>` release. main only ever gets the commit
the merge queue checked. The org's attic cache (over the tailnet) makes
the checks fast; add the repo's `cache-push` environment (the CI docs
page).

One-time setup for a new repo:

```sh
# Settings > Pages > Source: GitHub Actions, then the branch ruleset:
gh api -X POST repos/external-systems/<repo>/rulesets \
  --input .github/rulesets/default.json
# The attic push environment: main and merge-queue refs only.
gh api -X PUT repos/external-systems/<repo>/environments/cache-push \
  --input - <<<'{"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}'
for b in main 'gh-readonly-queue/main/*'; do
  gh api -X POST repos/external-systems/<repo>/environments/cache-push/deployment-branch-policies -f name="$b" -f type=branch
done
# then its secret ATTIC_PUSH_TOKEN (the CI docs page)
```

Private flake inputs (e.g. external-systems/secrets): give the repo access to
the `NIX_APP_CLIENT_ID` org variable and `NIX_APP_PRIVATE_KEY` org secret and set
`private-repos: secrets` under `with:` in `ci.yml`.
