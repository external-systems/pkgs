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
| `packages.bootstrap-state` | `hetzner-s3` backend: makes the bucket, proves the lock |
| `legacyPackages.infra.<stack>` | `configuration`, `tofu`, `providers`, for inspection: `nix build .#infra.<stack>.configuration` |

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

## The shell side

`devenv.yaml`:

```yaml
imports:
  - org-pkgs/devenv
  - org-pkgs/devenv/terranix
```

| Script | Does |
|---|---|
| `plan <stack>` | `init`, then a plan saved encrypted to `.tofu/<stack>/tfplan` |
| `apply <stack>` | applies exactly that plan, then `facts`. Refuses on `main`, with uncommitted `.nix`/`infra/` changes, or without a saved plan |
| `facts <stack>` | writes and stages `infra/<stack>/facts.json` |
| `tofu <stack> <args>` | any other tofu command |
| `env-check [stack]` | resolves the `.env.schema`, values masked |
| `bootstrap-state` | the state bucket, once |

`.gitignore`: `.tofu/`, `.env`, `.env.*`, `!*.env.schema`.

## Secrets

`infra/.env.schema` holds `op://` references only, in a 1Password vault
named like the repo. Typical: the provider token (`HCLOUD_TOKEN`), the
S3 key (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`),
`TF_VAR_state_passphrase`. Never a secret in a tofu output, Nix code or
a commit. The org rule: the external-systems skill,
`references/secrets.md` and `references/infra-repos.md`.

## Gates

Agents may run `plan`, `facts`, `env-check` and read-only `tofu`
commands. `apply`, `destroy`, `import`, `state` changes and
`bootstrap-state` are the owner's. The flow: PR, plan, the owner applies
from the branch and commits `facts.json`, merge.
