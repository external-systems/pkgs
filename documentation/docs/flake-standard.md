# Org flake standard

Every external-systems repo has the same shape. A developer needs Nix (with
its sandbox on, the default) and devenv; nothing else.

## Layout

```
flake.nix / flake.lock      one org-pkgs input (nixpkgs, flake-parts,
                            import-tree follow it); imports
                            inputs.org-pkgs.flakeModules.default
flake-parts/                the repo's own modules (import-tree)
devenv.yaml / devenv.lock   org-pkgs input (this repo), nixpkgs and
                            git-hooks follow org-pkgs, imports
                            org-pkgs/devenv
devenv.nix                  this repo's languages, services, processes
documentation/              docs/*.md, slides/slides.md; optional
                            flake-module.nix (docs.* overrides)
```

No `dev/flake.nix`, no `dev/flake.lock`, no partition: every dev tool
(treefmt, MkDocs, reveal.js) comes from pkgs, which every repo already
locks, so a second lock would protect nobody. That holds for pkgs
itself too.

Start a repo from the template:

```sh
nix flake init -t github:external-systems/pkgs
```

## What pkgs provides

| Piece | Gives |
|---|---|
| `flakeModules.treefmt` | alejandra, deadnix, nixf-diagnose, shellcheck, sizelint, statix as treefmt programs: `formatter`, `checks.treefmt` |
| `flakeModules.docs` | MkDocs site + reveal.js deck: `packages.documentation`, `packages.slides`, `apps.watch-documentation`, `apps.serve-slides`. See [Docs and slides](docs-and-slides.md) |
| `flakeModules.vmTests` | NixOS VM tests from `vm-tests/*.nix`: `legacyPackages.vmTests`, `apps.vm-test`, eval-only checks. See [VM tests](vm-tests.md) |
| `flakeModules.python` | uv2nix for repos with `pyproject.toml` + `uv.lock`: packages versioned `<major>.<minor>.<commits>`, apps, checks (pytest, ty, uv-lock, version), ruff in treefmt, the `python-cli` VM test. See [Python](python.md) |
| `flakeModules.terranix` | OpenTofu stacks from `infra/<stack>/default.nix`: `tofu-<stack>` wrappers through varlock, offline validate checks, state backend and encryption, `state-check`. See [Terranix](terranix.md) |
| `flakeModules.default` | treefmt, docs, vmTests, python, terranix, `checks.lock-sync`, `checks.git-hooks`, `apps.sync-locks`, `apps.flake-check` (the evaluation-warning gate, below), and the docs and slides builds as checks |
| `devenv/` (imported by `devenv.yaml`) | the org shell: `fmt`, `check`, `sync-locks`, `docs`, `slides`, `vm-test`, `worktree`, `gh-prefetch` scripts, the `fmt` git hook (below), `devenv up` docs + slides processes, `devenv test` gates |
| `devenv/python/` (`org-pkgs/devenv/python`) | Python repos: the editable uv2nix venv, `uv`, `ruff`, `ty`, the uv settings. See [Python](python.md) |
| `devenv/terranix/` (`org-pkgs/devenv/terranix`) | Repos with stacks: `plan`, `apply` (gated), `facts`, `tofu`, `env-check`, `state-check`. See [Terranix](terranix.md) |
| `templates.default` | the whole layout for a new repo |

The flake modules are bound to pkgs' own `treefmt-nix` and `reveal-js`
inputs, so a repo declares neither. They add two small nodes to every
`flake.lock`; Nix fetches them only when formatting or building docs.

## Daily commands (inside the devenv shell)

| Command | Does |
|---|---|
| `fmt` | format and lint (treefmt) |
| `check` | `nix run .#flake-check`: `nix flake check`, failing on dangerous evaluation warnings. Remembers the tree it passed, so the `pre-push` hook does not check it again |
| `push` | instead of `git push`: `check` when needed, push, then the commit status `local / flake-check` the ruleset requires ([CI](ci.md)) |
| `docs-build` | `nix build .#documentation -o result-docs`; open `result-docs/index.html` from disk |
| `devenv up` | live docs on :8981 and slides on :8982 |
| `devenv test` | treefmt check and lock sync, no VMs |
| `worktree sync [repo...]` | before reading another repo's clone: fast-forward every clone next to this one to `origin/main`, and name each one it could not (another branch, changes, diverged, no network). `check-consumers` runs it itself |
| `sync-locks` | after `nix flake update org-pkgs` (or `clanServices`, in a clan repo): re-pin `devenv.lock` |
| `vm-test` | NixOS VM tests: `--list`, `<name>`, `--all [--serial]` (side by side within `vmTests.parallel`), `--remote`, `--rebuild`, `--resume`, `--check`, `--driver`. Never in `checks` |
| `gh-prefetch <source.drv>...` | a GitHub source a build cannot download (HTTP 429): fetched with the read-only token `github-public-read` (1Password, Private) over the API, added under the derivation's own hash. See below |

### GitHub rate limits: gh-prefetch

Sources from GitHub (`fetchFromGitHub`, `fetchurl` of a github.com URL)
are downloaded by curl inside the build sandbox, with no token: Nix's
`access-tokens` and `netrc-file` cover flake inputs and substituters,
not these. GitHub limits them per address, and a big archive (a kernel)
can hit HTTP 429 on a dev machine and on the remote builder alike.

1. Most sources never reach GitHub: attic's `dev` cache holds every path
   a dev machine or euc-hel-0 has built or fetched (watch-store), so a
   source is downloaded once for the org.
2. For the first download that fails with 429, take the source `.drv`
   from the error (`Cannot build '/nix/store/...-source.drv'`) and run
   `gh-prefetch <that .drv>`. It reads the token through varlock
   (`devenv/gh-prefetch.env.schema`, one approval), downloads archives
   over `api.github.com` (an account's limit), and runs `nix store
   prefetch-file --expected-hash` with the derivation's own hash: a file
   that does not match is refused, so the token cannot change what is
   built. watch-store then pushes the path to attic.
3. Rebuild; with `--max-jobs 0` the remote builder gets the path from
   this store.

The token: fine-grained, resource owner the owner's user, no repository
access and no permissions (it still reads every public repository, with
an account's limit); item `github-public-read`, field `credential`. It is
sent to GitHub hosts only.

## Git hooks

Every org repo has git hooks, the same way it has the devenv shell: there
is no opt-out. The org shell installs two:

- `pre-commit` runs `nix fmt -- --ci`: the commit stops when anything is
  unformatted (treefmt fixes the files; `git add` them and commit again).
- `pre-push` runs `check --if-needed`: the push stops when the commit's
  tree has no passed `check`. A tree that `check` already passed is not
  checked again ([CI](ci.md)).
 The hooks come from
[cachix/git-hooks.nix](https://github.com/cachix/git-hooks.nix) through
devenv and run under prek. They are the gate: GitHub Actions checks
nothing ([CI](ci.md)). Never commit or push with `--no-verify`; fix what the hook
reports. Agents are held to that by the ground rules and, for claude, by
a hook that blocks the skip (external-systems/modules,
`homeSpec.agents.gitHookGuard`).

Every repo carries two lines for them. devenv reads inputs from the repo's
own `devenv.yaml` only (not from the imported `org-pkgs/devenv`), so each
repo follows the pkgs pin, and `sync-locks` keeps it in step.
`checks.git-hooks` (in `flakeModules.default`) fails `check` when either line
is missing; without the input the shell would not start at all:

```yaml
# devenv.yaml, under inputs:
  git-hooks:
    follows: org-pkgs/git-hooks
```

```gitignore
# .gitignore: the shell writes this link into the nix store
.pre-commit-config.yaml
```

When a repo moves to a pkgs with mandatory hooks: `nix flake update
org-pkgs`, `nix run .#sync-locks` (outside the shell, which cannot start
before the input is there), then the two lines and `devenv shell -- true`.

A repo adds its own hooks in `devenv.nix`:

```nix
git-hooks.hooks.my-lint = {
  enable = true;
  entry = "my-lint";
  pass_filenames = false;
  stages = ["pre-commit"];
};
```

Keep a repo's own hooks fast (seconds). A gate that needs the network
or the repo's CLI goes into `org.check.extraCommands` instead: `check`
runs it, and so does the `pre-push` hook, once per tree.

**Worktrees.** Git keeps hooks in the clone's `.git/hooks`, so every
worktree runs the same hooks, but each reads its own
`.pre-commit-config.yaml`, which the devenv shell writes. A worktree that
never entered the shell cannot commit (`config file not found`): enter it
once (`devenv shell -- true`, or any `fmt`). `worktree new` does that for
you. A branch from before its repo had git hooks has no config at all:
rebase it onto `main`.

## Quiet output

`check` and `fmt` print their progress only to a terminal. With no
terminal on stdout (a coding agent, a pipe, a git hook) the output goes
to `.devenv/state/check.log` or `fmt.log`, and the script prints the
result alone: one line for a pass (plus the count of evaluation
warnings), and for a failure the output itself when it is short, or
else its error lines and its last 80 lines. `ORG_VERBOSE=1 check`
prints everything anywhere. The rule is one file, `devenv/quiet.sh`.

A command run as `devenv shell -- <cmd>` also prints devenv's own task
lines; devenv has no switch for them. Inside the repo's devenv shell
there is no wrapper and no such line, so start a coding agent from
there.

## Evaluation warnings

`check` (and with it the `pre-push` hook) runs `nix run .#flake-check`: `nix flake check`, then the
evaluation warnings from its log, deduplicated. Ordinary warnings
(deprecations, renames) are listed and pass: fix them when convenient.
A warning that matches `evalWarnings.deny` fails the run, because it
means configuration is silently ignored, removed or insecure:

| Pattern (grep -E) | Means |
|---|---|
| `no longer has any effect`, `has no effect` | an option you set does nothing |
| `has been removed` | a setting or package is gone |
| `is insecure`, `known vulnerabilities` | an insecure package was allowed |
| `The option .* defined .* does not exist` | a definition goes nowhere |

A repo adds its own with `evalWarnings.deny = lib.mkAfter ["..."];` in
a module under `flake-parts/`.

## Badges

Every public repo shows the same row of [shields.io](https://shields.io)
badges under the title of its `README.md` and `documentation/docs/index.md`
(the template has both, with `CHANGE-ME` as the repo name):

| Badge | Shows | Needs |
|---|---|---|
| ci | the `ci` workflow on `main` (docs deploy and release) | the org CI |
| release | the latest `w.x.<commits>` tag | the org CI's `release` job |
| docs | whether `https://<repo>.external.systems/` answers | Pages with the custom domain |
| license | the `LICENSE` file's license | a `LICENSE` file |
| built with Nix | static | nothing |

Drop a badge whose "needs" the repo lacks yet. Private repos (secrets,
gitops) get no badges: shields.io asks GitHub as an anonymous client, so
a private repo looks like it does not exist. On a docs build opened from
disk without internet, the badges show their text labels.

## Docs without a server

`nix build .#documentation` builds the static site with the deck embedded
at `slides/`, and `nix build .#slides` builds the deck alone. Open
`result/index.html` straight from disk (`firefox result/index.html`,
`zen result/index.html`). The site uses `use_directory_urls: false` and
Material's `offline` plugin so links and search work over `file://`.

## Why the input is `org-pkgs`

The repo is external-systems/pkgs, but every `flake.nix` and `devenv.yaml`
names the input `org-pkgs`. `pkgs` means the nixpkgs package set everywhere
else (module arguments, `perSystem`), and devenv passes every `devenv.yaml`
input to `devenv.nix` as a module argument, so an input named `pkgs`
replaces nixpkgs' `pkgs` and fails with "attribute 'bash' missing".

## Two lockfiles, one nixpkgs

`flake.lock` and `devenv.lock` must resolve nixpkgs to the same rev, and
git-hooks too. `checks.lock-sync` fails when they
drift and names the fix. The bump flow is always
`nix flake update org-pkgs`, then `sync-locks`, in one commit.

A clan repo's shell also imports `clanServices/devenv/clan`. Its
`clanServices` revision must be the same in both locks too:
`nix flake update clanServices`, then `sync-locks`.
