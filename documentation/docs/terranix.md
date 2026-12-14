# Terranix and OpenTofu

Infrastructure as Nix, the org way. A repo puts one terranix module per
**stack** in `infra/<stack>/default.nix`; `flakeModules.default` (via
`flakeModules.terranix`) and the devenv module `org-pkgs/devenv/terranix`
do the rest. The repo declares no terranix input: pkgs pins it.

## Layout

```
infra/
├── .env.schema              varlock: op:// references for every stack
├── <stack>/
│   ├── default.nix          the stack: a terranix module
│   ├── .env.schema          optional: this stack's own credentials
│   └── facts.json           optional: written by `facts <stack>`, committed
.tofu/<stack>/               gitignored workdir: config link, encrypted saved plan
```

One stack is one OpenTofu state. Split stacks by provider and
environment (`hcloud-test`, `hrobot-prod`), never by file count.

## The flake side

| Output | What |
|---|---|
| `packages.tofu-<stack>` | `tofu` for the stack: links the config into `.tofu/<stack>`, runs inside `varlock run` (credentials from 1Password for that command, redacted) |
| `checks.tofu-validate-<stack>` | offline `tofu validate` against the Nix-built providers |
| `checks.tofu-test-stack-<stack>` | a test stack (`infra.stacks.<stack>.test = true`) has no `prevent_destroy` |
| `packages.bootstrap-state` | `hetzner-s3` backend: makes the bucket, proves the lock |
| `legacyPackages.infra.<stack>` | `configuration`, `tofu`, `providers`, `settings` (what the shell reads), for inspection: `nix build .#infra.<stack>.configuration` |

A stack module gets:

- the arg `stack` (its name), plus `infra.extraArgs` and its own
  `infra.stacks.<stack>.extraArgs` (a repo's data, such as a fleet);
- the state module: the backend from `infra.state` and enforced state
  and plan encryption (`TF_VAR_state_passphrase`);
- `infra.facts`: set it and the stack gets one non-sensitive output
  `facts`, which `facts <stack>` writes to `infra/<stack>/facts.json`.
  tofu refuses to build it from a secret.

Providers are **inferred** from the stack's own
`terraform.required_providers` (`hetznercloud/hcloud` becomes nixpkgs'
`terraform-providers.hetznercloud_hcloud`). Override with
`infra.stacks.<stack>.providers = p: [ ... ];`.

Settings, in any module under `flake-parts/`:

```nix
_: {
  infra = {
    state = {
      backend = "hetzner-s3";   # null: local state (experiments only)
      bucket = "my-repo-tfstate";
      location = "hel1";
    };
    extraArgs.fleet = import ../fleet.nix;   # optional
  };
}
```

`hetzner-s3`: Hetzner Object Storage, key `<stack>/terraform.tfstate`,
OpenTofu's S3 lock file (`use_lockfile`). Hetzner refuses conditional
writes on versioned buckets, so the bucket stays unversioned. Put it in
a Hetzner project of its own.

**State history.** An unversioned bucket keeps no old state, so `apply`
first copies the current state object to `<stack>/history/<UTC
time>.tfstate` (server-side: it stays encrypted), keeping the newest
`infra.state.history` (100). Same `varlock run` as the apply: no extra
1Password approval. To roll back, copy a history object over
`<stack>/terraform.tfstate` (the owner, with the stack's lock free).

**Test stacks.** `infra.stacks.<stack>.test = true` marks a stack that
is brought up and torn down whole: its check fails on any
`prevent_destroy`, and plans say "(test stack)". Whether agents may
apply it is the repo's `AGENTS.md`.

## The shell side

`devenv.yaml`:

```yaml
imports:
  - org-pkgs/devenv
  - org-pkgs/devenv/terranix
```

| Script | Does |
|---|---|
| `plan <stack>` | `init`, then a plan saved encrypted to `.tofu/<stack>/tfplan`, stamped with the commit and time, and a summary (counts per action and resource type) |
| `destroy <stack>` | the same for a destroy of the whole stack |
| `apply <stack>` | backs up the state, applies exactly the saved plan, then `facts` (after a destroy: removes `facts.json`). Refuses on `main`, with uncommitted `.nix`/`infra/` changes, without a saved plan, with a plan from another commit, or one older than `org.terranix.planMaxAge` (30 min) |
| `teardown-check <stack>` | after a destroy: the state is empty and every `org.terranix.teardownChecks.<stack>` command prints nothing |
| `facts <stack>` | writes and stages `infra/<stack>/facts.json` |
| `tofu <stack> <args>` | any other tofu command |
| `env-check [stack]` | resolves the `.env.schema`, values masked |
| `bootstrap-state` | the state bucket, once |

A test cycle is `plan`, `apply`, the tests, `destroy`, `apply`,
`teardown-check`. Provider leftovers are repo knowledge, so the repo
lists them in `devenv.nix`:

```nix
org.terranix.teardownChecks.clan-test = {
  servers = "hcloud server list -o noheader -l stack=clan-test";
  dns = "flarectl dns list --zone example.org | grep -F .infra.example.org || true";
};
```

`.gitignore`: `.tofu/`, `.env`, `.env.*`, `!*.env.schema`.

## Secrets

`infra/.env.schema` holds `op://` references only, in a 1Password vault
named like the repo. Typical: the provider token (`HCLOUD_TOKEN`), the
S3 key (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`),
`TF_VAR_state_passphrase`. Never a secret in a tofu output, Nix code or
a commit. The org rule: the external-systems skill,
`references/secrets.md` and `references/infra-repos.md`.

## Gates

Agents may run `plan`, `facts`, `env-check`, `teardown-check` and
read-only `tofu` commands. `apply`, `destroy`, `import`, `state`
changes and `bootstrap-state` are the owner's, except on a test stack
the repo's `AGENTS.md` names: agents apply and destroy it, and always
destroy it when its tests end. The flow: PR, plan, apply from the
branch, commit `facts.json`, merge.
