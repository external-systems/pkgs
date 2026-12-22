# CI: local checks, GitHub publishes

The check is local. GitHub Actions runs on `main` only, and only to
publish. Nothing runs on a pull request, and `nix flake check` never
runs in GitHub Actions.

| Where | When | Does |
|---|---|---|
| `pre-commit` hook | every commit | `nix fmt -- --ci`: fails on any formatting or lint finding. |
| `pre-push` hook | every push | `check --if-needed`: `nix run .#flake-check` (`nix flake check`, failing on dangerous evaluation warnings) and the repo's `org.check.extraCommands`. Skipped when this git tree already passed. |
| `push` script | you run it instead of `git push` | The check (when needed), `git push`, then the commit status `local / flake-check` on the pushed commit. |
| Ruleset | every merge to `main` | A PR, squash only, signed commits, and the status `local / flake-check` on the PR's head. |
| `ci / deploy` | pushes to `main`, manual runs | Builds `.#documentation` and deploys it to GitHub Pages (docs, deck at `/slides/`). `pages: false` skips it, for a repo whose docs must not be published (secrets). |
| `ci / release` | pushes to `main`, manual runs | Tags `<major>.<minor>.<commits>` and publishes a GitHub release. |

`.github/workflows/org-ci.yml` here holds the two jobs; each repo calls
it from a ten-line `ci.yml`. A change to `org-ci.yml` reaches every repo
on its next push to `main`, with no PR per repo.

## The loop

```sh
worktree new my-change        # a branch from origin/main, in its own worktree
# edit
git add -A && fmt && check    # check remembers the tree it passed
git commit                    # pre-commit: fmt
push                          # no second check; posts local / flake-check
gh pr create
gh pr merge --squash          # at once: nothing to wait for
```

- **A tree is checked once.** A passed `check` is remembered by git tree
  id in `<clone>/.git/org-check/`, shared by every worktree of the clone.
  `check` remembers the tree when the working directory equals the index
  (after `git add -A`), so the commit made from it is already passed and
  `push` skips the check. Only a plain `check` counts: `check
  --no-build` or any other argument is not remembered.
- **`git push` alone is still gated** by the `pre-push` hook, but it
  posts no status, so the PR cannot merge. Use `push`.
- **Push from inside the devenv shell.** `org.check.extraCommands` may
  need the shell's tools (`clan vars check`).
- **Uncommitted changes.** The hook checks the working directory. When
  it differs from `HEAD` and `HEAD`'s tree has no passed check, the push
  stops: commit or stash first.
- **Never skip the hooks** (`--no-verify`, `core.hooksPath`): they are
  the only check there is.
- **Someone else's branch** (a Dependabot PR): `gh pr checkout <n>` in a
  worktree, then `push`. It checks the branch and posts the status.

## What the gate proves, and what it does not

- Every commit pushed from an org shell passed `check` on its own tree.
- On a public repo the ruleset refuses a merge whose head commit has no
  `local / flake-check` status. A commit made on github.com, or pushed
  from a machine without the shell, cannot merge until someone runs
  `push` on it.
- **Private repos have no rulesets** on GitHub Free. There the hook is
  the whole gate; `push` still posts the status, for the record.
- **The status is a record, not a proof.** Anyone with write access can
  post it by hand. It stops accidents, not a person who wants to cheat.
  Only the owner and their agents have write access.
- **`main` can break when two PRs pass alone and fail together.** No
  merge queue rebuilds the combination. The next `check` on any branch
  from `main` finds it. This is the price of merging at once.
- A broken docs build fails `ci / deploy` on `main`; the same build is a
  flake check (`checks.documentation`), so `check` finds it first.

## Caching

- **Your machines** substitute from attic on euc-hel-0 over the tailnet
  (the caches `private`, `public` and `dev`) and push every new store
  path to `dev` (`attic watch-store`). A check one machine or agent ran
  is a cache hit for the next. This is where the speed comes from.
- **GitHub Actions uses no binary cache of ours**: no tailnet, no attic,
  no Cachix. The docs build takes everything heavy from
  `cache.nixos.org` and builds a few small derivations in seconds. The
  `deploy` job keeps `~/.cache/nix` (unpacked flake inputs, the eval
  cache) in the GitHub Actions cache, keyed by `flake.lock`.
- The org variables and secrets the old CI used can be deleted:
  `HEADSCALE_URL`, `ATTIC_URL`, `ATTIC_PUBLIC_KEYS`,
  `HEADSCALE_CI_AUTHKEY`, `ATTIC_PULL_TOKEN`, each repo's `cache-push`
  environment, and the `tag:ci` rule of the tailnet policy.

## Adopting it in a repo

1. Copy `templates/default/.github/workflows/ci.yml` (new repos from
   `nix flake init -t github:external-systems/pkgs` already have it) and
   set `major` and `minor`.
2. Delete the repo's other workflows.
3. Settings → Pages → Source: **GitHub Actions**.
4. If it has private flake inputs: see
   [Private flake inputs](#private-flake-inputs).
5. Apply the ruleset, which requires **`local / flake-check`**, see
   [Ruleset](#ruleset).
6. Settings → General → Pull Requests: **Automatically delete head
   branches**
   (`gh api -X PATCH repos/external-systems/<repo> -F delete_branch_on_merge=true`).

Keep the caller job id `ci` in every repo so the job names are the same
everywhere.

Callers pin `@main`: one maintainer. Dependabot
(`.github/dependabot.yml`) keeps the actions `org-ci.yml` uses current,
once, for every repo. Its PRs do not merge by themselves: check one out,
run `push`, and merge it by hand. A merged bump reaches every repo at
once.

## Versioning

The `release` job tags `<major>.<minor>.<patch>`:

- **major** is set by `with: {major: N}` in the caller (default `0`).
  Bump it by hand for a breaking release, and reset `minor` to `0` in
  the same change.
- **minor** is the rolling release series, set by `with: {minor: N}` in
  the caller. Bump it by hand to start a new series.
- **patch** is `git rev-list --count HEAD`: the number of commits on
  `main` since the first one. It only grows because the ruleset forbids
  force-pushes. With squash merges it goes up by one per PR.

An existing tag is left alone, so re-running a job is safe.

Re-running `deploy` is safe too: its Pages artifact is named per attempt
(`github-pages-<attempt>`). Now and then GitHub does not list the
artifact right after its upload ("No artifacts named github-pages-1
were found"): the job waits 30 seconds and tries the deploy once more.
A deploy that fails twice is re-run by hand.

## Costs

- Two short jobs per push to `main`: `deploy` (about two minutes) and
  `release` (seconds, no Nix). A repo with `pages: false` runs `release`
  only.
- Nothing per PR, per push to a branch, or per merge attempt.
- Public repos run on GitHub's free minutes; private repos pay for
  `release` alone.

## Private flake inputs

`nix` fetches `github:` inputs through the GitHub API, which ignores git
credentials and SSH keys, so the `deploy` job gives nix a token as
`access-tokens`. They pick, in order:

1. **GitHub App (recommended).** Create an org-owned GitHub App with
   repository permission *Contents: read*, install it on the private repos
   (e.g. `external-systems/secrets`) only. Add its **Client ID**
   (`Iv23…`, from the App's settings page) as the *variable*
   `NIX_APP_CLIENT_ID` (it is not sensitive) and its private key as the
   secret `NIX_APP_PRIVATE_KEY`. Pass `private-repos: secrets`
   under `with:`. Each run mints a one-hour token scoped to those
   repos; nothing expires or needs rotating.
2. **Fine-grained PAT.** Resource owner `external-systems`, only the
   private repos selected, *Contents: read-only*. Add it as
   `NIX_GITHUB_TOKEN`. It expires (max one year), so it needs rotating.
3. Neither: `github.token`, which is enough for public inputs and lifts
   the anonymous rate limit.

`git+https://` inputs and uv2nix git dependencies (a private org Python
library in `uv.lock`) go through Nix's git fetcher instead, which ignores
`access-tokens` and uses git's credentials. When the App or the PAT is
set, the job also points git at the same token
(`url.https://x-access-token:<token>@github.com/.insteadOf`); with
neither, git clones anonymously, which public repos need.

Put them on the **org** (Settings → Secrets and variables → Actions)
rather than on each repo: the secret with *Selected repositories* (only
the repos that need it, e.g. `home`), the variable on any visibility
that includes those repos. The caller's `secrets: inherit` passes the
secret through, and `vars` in the reusable workflow reads the caller's
variables; a repo without both falls back to the next option.

A **deploy key** is an SSH key, so it only works if the input is written
`git+ssh://git@github.com/external-systems/secrets` and the job loads the
key into an ssh-agent. That changes the flake for every user and only
covers one repo per key, so prefer the App.

No workflow runs on a pull request, so a stranger's PR can't read them.

## Ruleset

The org-standard branch ruleset for `main`, the one pkgs runs. New repos get it as
`templates/default/.github/rulesets/default.json`:

```json
{
  "name": "default",
  "target": "branch",
  "enforcement": "active",
  "conditions": {
    "ref_name": {
      "include": ["~DEFAULT_BRANCH"],
      "exclude": []
    }
  },
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    { "type": "required_linear_history" },
    { "type": "required_signatures" },
    {
      "type": "pull_request",
      "parameters": {
        "required_approving_review_count": 0,
        "dismiss_stale_reviews_on_push": false,
        "require_code_owner_review": false,
        "require_last_push_approval": false,
        "required_review_thread_resolution": false,
        "allowed_merge_methods": ["squash"]
      }
    },
    {
      "type": "required_status_checks",
      "parameters": {
        "strict_required_status_checks_policy": false,
        "do_not_enforce_on_create": false,
        "required_status_checks": [
          { "context": "local / flake-check" }
        ]
      }
    }
  ],
  "bypass_actors": [
    { "actor_id": null, "actor_type": "OrganizationAdmin", "bypass_mode": "pull_request" }
  ]
}
```

- **`local / flake-check`** is a commit status, posted by `push` with the
  pusher's own token after a passed `check`. It has no `integration_id`:
  it does not come from a GitHub App.
- **No merge queue.** A PR with the status merges at once
  (`gh pr merge --squash`).
- `strict_required_status_checks_policy: false`: a branch need not be
  up to date with `main`. With `true`, every merge would force a rebase
  and a new check of every other open PR.
- `bypass_mode: pull_request` lets an admin merge a PR past the rules
  but not push straight to `main`.
- Apply to one repo with
  `gh api -X POST repos/external-systems/<repo>/rulesets --input .github/rulesets/default.json`
  (or `PUT .../rulesets/<id>` to replace an existing one).
- GitHub Free: no org rulesets, and no rulesets on private repos.

## Protecting public repos

The repos are public but only you and your bots contribute.

- **Turn off outside PRs.** Settings → General → Features → Pull
  requests: *Collaborators only*. Anyone can still read and comment, but
  only collaborators with write access can open PRs.
- **No workflow runs PR code.** `ci.yml` triggers on pushes to `main`
  and manual runs only, so a PR, from a fork or not, never starts a job
  and never sees a secret.
- **Read-only token by default.** Org settings → Actions → General →
  Workflow permissions: **Read repository contents and packages
  permissions**. The workflow grants `contents: write` or `pages: write`
  per job.
- **Only collaborators can merge**, and the ruleset makes every change go
  through a PR whose head has `local / flake-check`.
- **Temporary lockdown.** Org settings → Moderation → Interaction limits
  restricts issues, comments and PRs to collaborators for up to six
  months, e.g. during spam.
- Never add `pull_request`, `pull_request_target` or `workflow_run`
  triggers in these repos.
