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

One stack is one OpenTofu state, named `<purpose>-<env>` (`clan-test`,
`clan-prod`). A stack holds every provider its purpose needs (servers
and their DNS names together), so it is never named after one provider.
Split by purpose, environment and blast radius, never by file count.

## The flake side

| Output | What |
|---|---|
| `packages.tofu-<stack>` | the stack's one entry: links the config into `.tofu/<stack>`, runs the gates, then one `varlock run` per verb (credentials from 1Password for that call, redacted). Verbs `--plan`, `--destroy`, `--apply`, `--up`, `--down`, `--teardown-check`, `--facts`, `--cli`, or any tofu command. Carries `share/terranix/settings.json` (`test`, `hasFacts`) |
| `checks.tofu-validate-<stack>` | offline `tofu validate` against the Nix-built providers |
| `checks.tofu-test-stack-<stack>` | a test stack (`infra.stacks.<stack>.test = true`) has no `prevent_destroy` |
| `packages.state-check` | `s3` backend: proves versioning, the repo's prefix and the lock, with the repo's own key |
| `legacyPackages.infra.<stack>` | `configuration`, `tofu`, `providers`, `settings`, `wrapper`, for inspection: `nix build .#infra.<stack>.configuration` |

A stack module gets:

- the arg `stack` (its name), `fleet` and `infra` (the fleet and the
  join, null without a fleet), plus `infra.extraArgs` and its own
  `infra.stacks.<stack>.extraArgs`;
- the org provider modules, off until enabled: `infra.hcloud`,
  `infra.dns.cloudflare` (see "Fleet and provider modules");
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
      backend = "s3";           # null: local state (experiments only)
      bucket = "external-systems-infra-tfstate";
      region = "eu-central-1";
      prefix = "my-repo";       # by convention the repo name
    };
    fleet = import ../fleet.nix;            # optional: see "Fleet and provider modules"
  };
}
```

**State.** The org keeps all state in one versioned AWS S3 bucket, in
an AWS account that holds nothing else. Each repo has a prefix: keys
are `<prefix>/<stack>/terraform.tfstate`, workspaces go under
`<prefix>/env:`, and OpenTofu's S3 lock file (`use_lockfile`) locks.
Each repo has its own IAM user, limited to its prefix: it can read,
write and list there, but cannot change the bucket or delete old
versions. A new repo needs that user and policy (the owner makes them)
and a 1Password item with its key.

`endpoint` points the backend at an S3-compatible service instead; it
turns on path style and skips the AWS-only checks.

**State history** is the bucket's versioning (old versions expire by
the bucket's lifecycle rule). To roll back, the owner copies an old
version over `<prefix>/<stack>/terraform.tfstate` with the stack's lock
free.

**Two AWS keys.** The state backend reads `AWS_ACCESS_KEY_ID` and
`AWS_SECRET_ACCESS_KEY`. The AWS provider reads the same names by
default, so a stack that uses it must give it its own key:

```nix
variable.aws_access_key_id.sensitive = true;
variable.aws_secret_access_key.sensitive = true;
provider.aws = {
  region = "eu-central-1";
  access_key = "\${var.aws_access_key_id}";
  secret_key = "\${var.aws_secret_access_key}";
};
```

with `TF_VAR_aws_access_key_id` and `TF_VAR_aws_secret_access_key` in
the stack's `.env.schema`. A stack whose AWS provider has no key of
its own fails to evaluate.

**Test stacks.** `infra.stacks.<stack>.test = true` marks a stack that
is brought up and torn down whole: its check fails on any
`prevent_destroy`, it gets `up` and `down`, and it records the branch
that applied it (a `terraform_data.test_branch` resource). A plan from
another branch is refused, since it would change that branch's
objects; a destroy is always allowed. Whether agents may
apply it is the repo's `AGENTS.md`.

## Fleet and provider modules

A repo whose stacks create servers describes them once, as **intent**,
and lets the org modules write the resources:

```nix
# flake-parts/infra.nix
{config, ...}: {
  flake.lib.infra = config.infra.join;     # the join, for the inventory
  infra.fleet = import ../fleet.nix;
}
```

```nix
# fleet.nix
{
  meta.name = "infra";                     # the `clan` label; null: no fleet
  dns = { zone = "example.org"; subdomain = "infra"; aliases.hs = "m0"; };
  stacks.clan-test = { provider = "hcloud"; publicPorts.tcp = ["443"]; };
  machines.m0 = { stack = "clan-test"; location = "hel1"; type = "cpx22"; ipv4 = true; };
  entries.edge = { stack = "clan-test"; kind = "floating"; family = "ipv6"; location = "hel1"; };
}
```

```nix
# infra/clan-test/default.nix: a stack is its modules and its ports
_: {
  infra.hcloud = {
    enable = true;
    firewall.extraRules = [{ protocol = "udp"; port = "51820"; description = "WireGuard"; }];
  };
  infra.dns.cloudflare.enable = true;
}
```

| Piece | What |
|---|---|
| `infra.fleet` | schema `flakeModules/terranix/fleet-schema.nix`: `meta.name`, `dns`, `stacks` (provider, publicPorts), `machines` (stack, location, type, ipv4, tags, labels, publicPorts), `entries`. A repo adds its own machine fields by declaring `infra.fleet.machines` again; it may set `labels` from them |
| facts | `infra/<stack>/facts.json`, schema `facts-schema.nix`, written by the provider modules' `facts` output. No free-form keys |
| `infra.join` | read-only: `fleet`, `facts`, `machines`/`entries` (`{intent, facts}`), `missing`, `errors`, `ofStack`. Also the stack arg `infra`; the fleet is the stack arg `fleet` |
| `checks.fleet` | fails on any `errors` (a fact for a machine not in the fleet, in the wrong stack, of another provider) |
| `infra.hcloud` | servers (labels `clan`, `stack`, the machine's `labels`; `image` default `debian-13`, never drift), the `nodes` firewall (ICMP, SSH from `var.admin_cidrs`, `firewall.extraRules`, the stack's publicPorts), a firewall per machine with ports of its own, floating IPs, the `admin` SSH key, and the facts. Credentials: `HCLOUD_TOKEN`, `TF_VAR_admin_ssh_public_key`, `TF_VAR_admin_cidrs` |
| `infra.dns.cloudflare` | `<machine>.<subdomain>.<zone>` AAAA (and A with IPv4), and the aliases, DNS-only, for the machines of this stack. The zone is only read. Credential: `CLOUDFLARE_API_TOKEN` (DNS edit on the zone) |

Each provider module also brings its **teardown checks** (every object
by its `stack=<stack>` label; DNS records under `.<subdomain>.<zone>`)
and its **CLI** (`cli <stack> hcloud ...`, `cli <stack> flarectl ...`,
with the stack's token). `infra.stacks.<stack>.teardownChecks` adds the
repo's own. The DNS check sees every record under the domain, so two
stacks sharing one domain would see each other's records: give each a
`subdomain` until a stack can depend on another.

## The shell side

`devenv.yaml`:

```yaml
imports:
  - org-pkgs/devenv
  - org-pkgs/devenv/terranix
```

| Script | Does |
|---|---|
| `plan <stack>` | `init`, provider versions, a plan saved encrypted to `.tofu/<stack>/tfplan`, stamped with the config's store path, the time and the branch, and a summary from `tofu show -json` (counts per action and resource type) |
| `destroy <stack>` | the same for a destroy of the whole stack |
| `apply <stack>` | applies exactly the saved plan, then `facts` (after a destroy: removes `facts.json`). Refuses on `main`, with uncommitted `.nix`/`infra/` changes, without a saved plan, with a plan of another config (the generated `config.tf.json`, so a docs commit needs no new plan), or one older than `org.terranix.planMaxAge` (30 min) |
| `up <stack>` | test stacks: plan and apply in one step, then `facts`. Refuses on `main` and with uncommitted changes |
| `down <stack>` | test stacks: destroy in one step, then `teardown-check`, all in one approval. Allowed on any branch |
| `teardown-check <stack>` | after a destroy: the state is empty and every `infra.stacks.<stack>.teardownChecks` command prints nothing |
| `facts <stack>` | writes and stages `infra/<stack>/facts.json` |
| `tofu <stack> <args>` | any other tofu command |
| `cli <stack> <name> <args>` | a provider CLI of the stack's modules (`hcloud`, `flarectl`) with its credentials, one approval |
| `env-check [stack]` | resolves the `.env.schema`, values masked |
| `state-check` | proves the state bucket works with the repo's key: versioning on, the prefix lists, a second create-only write is refused. Changes nothing lasting. Once per new repo and after a policy change |

Each script is one `varlock run`, so one 1Password approval. A test
cycle is `up`, the tests, `down`: two approvals (was about nine).
`plan`/`destroy` and `apply` stay for production stacks, so a person
reads the plan before it applies. varlock is a Nix package of org-pkgs
(`pkgs.varlock`, also `org.terranix.varlock` in the shell), one version
for the wrappers and the shell, no download per run.

Provider leftovers are repo knowledge, so the repo lists them per stack
in the flake. They run in the repo root inside the stack's own
`varlock run`, with its provider tokens set, so the check costs no
approval of its own. Read-only commands only:

```nix
infra.stacks.clan-test.teardownChecks = pkgs: {
  servers = "${pkgs.hcloud}/bin/hcloud server list -o noheader -l stack=clan-test";
  dns = "CF_API_TOKEN=$CLOUDFLARE_API_TOKEN ${pkgs.flarectl}/bin/flarectl dns list --zone example.org | grep -F .infra.example.org || true";
};
```

`.gitignore`: `.tofu/`, `.env`, `.env.*`, `!*.env.schema`.

## Secrets

`infra/.env.schema` holds `op://` references only, in a 1Password vault
named like the repo. Typical: the provider token (`HCLOUD_TOKEN`), the
state key (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`),
`TF_VAR_state_passphrase`. Never a secret in a tofu output, Nix code or
a commit. The org rule: the external-systems skill,
`references/secrets.md` and `references/infra-repos.md`.

## Gates

Agents may run `plan`, `facts`, `env-check`, `teardown-check`,
`state-check` and read-only `tofu` commands. `apply`, `destroy`,
`import` and `state` changes are the owner's, except on a test stack
the repo's `AGENTS.md` names: agents apply and destroy it, and always
destroy it when its tests end. The flow: PR, plan, apply from the
branch, commit `facts.json`, merge.
