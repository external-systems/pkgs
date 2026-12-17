# CI: the org workflow

Every external-systems repo is a flake with MkDocs + reveal.js docs, so
every repo runs the same CI: `.github/workflows/org-ci.yml` here, called
from a ten-line `ci.yml` in each repo. A change to `org-ci.yml` reaches
every repo on its next run, with no PR per repo.

| Job | Runs on | Does |
|---|---|---|
| `ci / flake-check` | PRs (not drafts), the merge queue, manual runs | `nix run .#flake-check` (`nix flake check`, failing on dangerous evaluation warnings; see the flake standard). The required status check. In the merge queue it first looks for a passed PR run of the very same git tree and reuses it; otherwise it runs the check and pushes what it built to attic. |
| `ci / queue` | pushes to `main` | Finds the merge queue's passed run for this exact commit, and whether that run built the check or reused a PR's. |
| `ci / publish` | pushes to `main` | With the queue's passed run and attic, no check: it builds `.#documentation` (a cache hit) and deploys it to GitHub Pages (docs, deck at `/slides/`). Without either (an admin merge, attic down) it runs the full check first. Then it tags `<major>.<minor>.<commits>` and publishes a GitHub release. `pages: false` skips the Pages build and deploy, for a repo whose docs must not be published (secrets). |
| `ci / cache-fill` | pushes to `main`, when the queue reused a PR's check | Runs the check on `main` and pushes it to attic, so the next PRs substitute it. Never blocks a merge. |

A PR that is up to date with `main` when it enters the queue is checked
once, on the PR: the queue's squashed commit has the same git tree, so
the queue reuses that run (about a minute instead of a full check) and
`cache-fill` builds it once more on `main`, after the merge, for attic.
When `main` moved since the PR's last run, or several PRs share one
queue run, the queue runs the full check. Drafts run nothing: mark the
PR ready (`gh pr ready`) to run the check.

**Why `main` stays safe.** The ruleset requires `ci / flake-check` and a
merge queue. The queue squashes the PR onto the current `main` (and the
PRs ahead of it), runs `flake-check` on that commit, and fast-forwards
`main` to the very same commit. The queue either runs `flake-check` on
that commit or finds a passed PR run whose commit has the identical git
tree (the tree id covers every file, `flake.lock` and the workflow
included, so the check would see exactly the same input). Only a run
whose `nix flake check` step itself passed counts. So every commit on
`main` passed `nix flake check` on its own tree, and `publish` checks
for the queue's run by commit SHA before it skips the check. PR runs
come only from trusted authors (the "Trusted author" gate), the same
people who could change the workflow in the queue anyway. A skipped draft run cannot help a
PR merge: drafts cannot merge, and the queue's run is not skipped.

The caller grants the union of the jobs' permissions; each job narrows
it, so `flake-check`, the only job that runs PR code, never holds
`contents: write`, `pages` or `id-token`.

## Adopting it in a repo

1. Copy `templates/default/.github/workflows/ci.yml` (new repos from
   `nix flake init -t github:external-systems/pkgs` already have it) and
   set `major` and `minor`.
2. Delete the repo's old workflows (`check.yml`, `pages.yml`, ...).
3. Settings → Pages → Source: **GitHub Actions**.
4. If it has private flake inputs: see
   [Private flake inputs](#private-flake-inputs).
5. Apply the ruleset, which requires **`ci / flake-check`**, see
   [Ruleset](#ruleset).
6. Settings → General → Pull Requests: **Allow auto-merge** and
   **Automatically delete head branches**
   (`gh api -X PATCH repos/external-systems/<repo> -F allow_auto_merge=true -F delete_branch_on_merge=true`).

The status check is named `<caller job id> / <job id>`. Keep the caller
job id `ci` in every repo so one ruleset fits all of them.

Callers pin `@main`: one maintainer, and every change to `org-ci.yml`
lands through a PR whose own CI ran it. Dependabot (`.github/dependabot.yml`)
keeps the actions it uses current, once, for every repo.

`dependabot-auto-merge.yml` turns on squash auto-merge for its minor and
patch bumps; they merge once `ci / flake-check` passes. Major bumps wait
for the owner.

## Versioning

The `publish` job tags `<major>.<minor>.<patch>`:

- **major** is set by `with: {major: N}` in the caller (default `0`).
  Bump it by hand for a breaking release, and reset `minor` to `0` in
  the same change.
- **minor** is the rolling release series, set by `with: {minor: N}` in
  the caller. Bump it by hand to start a new series.
- **patch** is `git rev-list --count HEAD`: the number of commits on
  `main` since the first one. It only grows because the ruleset forbids
  force-pushes. With squash merges it goes up by one per PR; with merge
  commits it also counts the PR's own commits.

An existing tag is left alone, so re-running a job is safe.

## Caching: attic behind the tailnet

The org's binary cache is attic on euc-hel-0, reachable only over the
org's Headscale tailnet (external-systems/clanServices `headscale` and
`attic`; home runs both on euc-hel-0). Runners join the tailnet for the
length of a job as ephemeral `tag:ci` nodes, and the Headscale policy
lets `tag:ci` reach attic's port and nothing else.

| Run | Pulls from | Pushes to |
|---|---|---|
| PR | `public`; a private repo also `private` (with `ATTIC_PULL_TOKEN`) | nothing |
| merge queue | the same | the repo's cache (`ATTIC_PUSH_TOKEN` from the `cache-push` environment), when it ran the check |
| `main` (`cache-fill`) | the same | the repo's cache, when the queue reused a PR's check |
| `main` (`publish`) | the same | nothing |

- **Which cache.** `public` for public repos without private inputs.
  `private` for private repos and for any repo with private inputs
  (`private-repos` set, or `NIX_GITHUB_TOKEN`): its outputs can hold
  private values, so they never go to `public`.
- **What gets pushed.** The store paths the check added (no `.drv`
  files). attic skips what cache.nixos.org already signs, and
  deduplicates in chunks.
- **Never a failure.** A failed tailnet join or an attic that does not
  answer is a warning: the job falls back to the GitHub Actions cache
  below and is only slower. A failed push never fails the queue.
- **The fetcher cache.** With attic, `~/.cache/nix` (unpacked flake
  inputs, the eval cache) still comes from the GitHub Actions cache, keyed
  by the locks, so inputs are not unpacked again (about 40 s per run on
  clanServices). `publish` fills and saves it on `main` when the locks
  change; PRs and the queue only restore it.
- **The runner's DNS is untouched** (`--accept-dns=false`): the attic
  host goes into `/etc/hosts` with its tailnet address.

### Setting it up

Org settings → Secrets and variables → Actions:

| Name | Kind | Value |
|---|---|---|
| `HEADSCALE_URL` | variable | Headscale's login URL, `https://hs.<domain>` |
| `ATTIC_URL` | variable | `http://euc-hel-0.<tailnet base domain>:8080`, no trailing slash |
| `ATTIC_PUBLIC_KEYS` | variable | the caches' public keys, space-separated (`clan vars get euc-hel-0 attic-cache-public-key/key.pub` and `attic-cache-private-key/key.pub`) |
| `HEADSCALE_CI_AUTHKEY` | secret, all repos | a reusable, ephemeral pre-auth key tagged `tag:ci` |
| `ATTIC_PULL_TOKEN` | secret, the repos that use `private` | the `pull-private` token: pulls `public` and `private` |

Per repo, the environment **`cache-push`** with deployment branches
`main` and `gh-readonly-queue/main/*`, and its secret
`ATTIC_PUSH_TOKEN`: the `ci-public` token (repos that use `public`) or
the `ci-private` token (repos that use `private`). An environment secret, never a repo or org
secret: a PR can change its own `ci.yml`, but it cannot run on a branch
the environment allows, so it cannot read the push token.

The CI key is made on euc-hel-0; the tokens and keys are clan vars of
the attic service (external-systems/clanServices `specs/attic.md`; the
home fleet docs, "Tailnet and binary cache"):

```sh
# on euc-hel-0: the tailnet user's id, then the CI key (90 days)
headscale users list
headscale preauthkeys create --reusable --ephemeral --tags tag:ci --expiration 2160h --user <id>
# in a home checkout (age key from 1Password)
clan vars get euc-hel-0 attic-cache-tokens/ci-public     # cache-push: ATTIC_PUSH_TOKEN (public)
clan vars get euc-hel-0 attic-cache-tokens/ci-private    # cache-push: ATTIC_PUSH_TOKEN (private)
clan vars get euc-hel-0 attic-cache-tokens/pull-private  # org secret ATTIC_PULL_TOKEN
clan vars get euc-hel-0 attic-cache-public-key/key.pub   # ATTIC_PUBLIC_KEYS
clan vars get euc-hel-0 attic-cache-private-key/key.pub  # ATTIC_PUBLIC_KEYS
```

The tokens expire after a year; regenerate the `attic-cache-tokens`
generator and set them again.

Without `HEADSCALE_URL`, `ATTIC_URL` and `HEADSCALE_CI_AUTHKEY`, every
job uses the GitHub Actions cache.

### Fallback: the GitHub Actions cache

Without attic the store lives in the GitHub Actions cache (10 GB per
repo, least recently used evicted) through
`nix-community/cache-nix-action`.

- **One writer.** Only `publish` on `main` (and manual runs) save. A PR
  can read caches from its base branch and `main`, but a cache it saved
  could only be read by that same PR, and it would push `main`'s cache
  out. With attic up, only the fetcher cache is saved here (above).
- **Layered keys.** The key is `nix-<os>-<arch>-<hash of locks>-<hash of
  .nix files>`. A miss falls back to the newest cache with the *same
  locks* (identical inputs, only local code changed), then to the newest
  cache of any lock.
- **Warm evaluation.** `~/.cache/nix` (unpacked flake inputs and the eval
  cache) is cached with the store.
- **GC and purge.** The store is GC'd to 5 GB (`gc-max-store-size`)
  before saving and older `main` caches are purged.
- **Cachix (optional).** `cachix-name: <name>` under `with:` and
  `CACHIX_AUTH_TOKEN` as an org secret: `main` pushes, the rest pull.

## Sharding

A repo with a long check splits it over parallel runners with
`shards: <2 to 4>` under `with:` in its `ci.yml`
(external-systems/clanServices uses 3).

- Each shard is a job `ci / flake-shard <n>` that builds every N-th
  check of `checks.<system>` (by name). Shard 0 also evaluates the whole
  flake and runs the warnings gate (`nix run .#flake-check -- --no-build`).
  Together they build what `nix flake check` builds.
- The job `ci / flake-check` then passes only when every shard passed, so
  the required check and the ruleset stay as they are. With one shard
  that job is skipped under another name and never stands in for the
  real check.
- Each shard joins the tailnet, substitutes and (in the queue) pushes on
  its own. The queue's reuse of a PR check needs every check job of that
  PR run to have passed.
- Worth it when one runner is the limit: a GitHub runner has 4 vCPUs (2
  cores) and 16 GB, so parallel checks inside one runner barely help.
  Public repos pay nothing for the extra runners; private repos pay one
  more job per shard.

## Costs

- One job per PR push, one per queue entry, `queue` and `publish` on
  `main` (plus `cache-fill` when the queue reused a PR's check); each GitHub
  job is billed in whole minutes, so `publish` does docs, Pages and the
  release in one runner.
- PR runs of the same branch cancel each other; queue and `main` runs
  never cancel.
- Public repos run on GitHub's free minutes; the savings that cost money
  are in the private repos.
- Batch merges: `min_entries_to_merge_wait_minutes` in the ruleset lets
  PRs queued close together share one queue run.

## Private flake inputs

`nix` fetches `github:` inputs through the GitHub API, which ignores git
credentials and SSH keys, so the workflows give nix a token as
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
set, the workflow also points git at the same token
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

Fork PRs never receive secrets (`pull_request`, never
`pull_request_target`), so a stranger's PR can't read them.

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
          { "context": "ci / flake-check", "integration_id": 15368 }
        ]
      }
    },
    {
      "type": "merge_queue",
      "parameters": {
        "merge_method": "SQUASH",
        "grouping_strategy": "ALLGREEN",
        "max_entries_to_build": 5,
        "min_entries_to_merge": 1,
        "max_entries_to_merge": 5,
        "min_entries_to_merge_wait_minutes": 0,
        "check_response_timeout_minutes": 60
      }
    }
  ],
  "bypass_actors": [
    { "actor_id": null, "actor_type": "OrganizationAdmin", "bypass_mode": "pull_request" }
  ]
}
```

- `merge_queue`: auto-merge puts a green PR in the queue, which runs
  `ci / flake-check` (`merge_group` in `ci.yml`) on the PR on top of the
  current `main` and the PRs ahead of it, then fast-forwards `main` to
  exactly that commit; `publish` relies on it. Two PRs that
  pass alone can't break `main` together, and no one has to update a
  branch that fell behind. Squash, because a merge-commit queue conflicts
  with linear history.
- `strict_required_status_checks_policy: false`: the queue does the
  "up to date" job. With `true` and no queue, auto-merge stalls on
  "Required to update" every time another PR merges first.
- `bypass_mode: pull_request` lets an admin merge a PR past the rules
  but not push straight to `main`.
- `integration_id` 15368 is GitHub Actions, so only Actions can satisfy
  the check.
- Apply to one repo with
  `gh api -X POST repos/external-systems/<repo>/rulesets --input .github/rulesets/default.json`
  (or `PUT .../rulesets/<id>` to replace an existing one). Org-wide:
  Org settings → Repository → Rulesets, targeting all repositories.

## Protecting public repos

The repos are public but only you and your bots contribute.

- **Turn off outside PRs.** Settings → General → Features → Pull
  requests: *Collaborators only*. Anyone can still read and comment, but
  only collaborators with write access can open PRs. (You can also
  disable PRs entirely for mirror-like repos.)
- **CI fails closed.** `flake-check` fails, not skips, for PR authors
  who aren't the owner, an org member, a collaborator or in
  `trusted-bots`. A skipped required check would count as passing.
- **Fork PR approval.** Org settings → Actions → General → *Approval for
  running fork pull request workflows*: **Require approval for all
  external contributors**.
- **Read-only token by default.** Same page → Workflow permissions:
  **Read repository contents and packages permissions**. The workflows
  grant `actions: write`, `contents: write` or `pages: write` per job.
- **Only collaborators can merge**, and the ruleset makes every change go
  through a PR with a green `ci / flake-check`.
- **Temporary lockdown.** Org settings → Moderation → Interaction limits
  restricts issues, comments and PRs to collaborators for up to six
  months, e.g. during spam.
- `pull_request_target` and `workflow_run` run with secrets on untrusted
  code; never use them in these repos.
