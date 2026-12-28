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
| `packages.tofu-<stack>` | the stack's one entry: links the config into `.tofu/<stack>`, runs the gates, then one `varlock run` per verb (credentials from 1Password for that call, redacted). Verbs `--plan`, `--destroy`, `--apply`, `--up`, `--down`, `--teardown-check`, `--facts`, `--cli`, or a tofu command that only reads. Carries `share/terranix/settings.json` (`test`, `hasFacts`) |
| `checks.tofu-validate-<stack>` | offline `tofu validate` against the Nix-built providers |
| `checks.tofu-test-stack-<stack>` | a test stack (`infra.stacks.<stack>.test = true`) has no `prevent_destroy` |
| `checks.tofu-env-<stack>` | the stack's `.env.schema` (with the schemas it imports) defines every variable a run needs: `TF_VAR_<name>` per tofu variable without a default, the providers' own (`HCLOUD_TOKEN`, `CLOUDFLARE_API_TOKEN`) and the `s3` backend's key. Names only: no 1Password read |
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
  stacks.clan-test.publicPorts.tcp = ["443"];
  machines.m0 = { provider = "hcloud"; stack = "clan-test"; location = "hel1"; type = "cpx22"; ipv4 = true; };
  entries.edge = { provider = "hcloud"; stack = "clan-test"; kind = "floating"; family = "ipv6"; location = "hel1"; };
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
| `infra.fleet` | schema `flakeModules/terranix/fleet-schema.nix`: `meta.name`, `dns`, `stacks` (`publicPorts`, named `firewalls` of ports), `machines` (`provider`, `stack`, `addressStack`, `location`, `type`, `arch`, `ipv4`, `spot`, `forwards`, `tags`, `labels`, `publicPorts`, `firewalls`), `entries` (`provider`, `stack`, `kind`, `family`, `location`), `storageBoxes` (`provider`, `stack`, `location`, `type`, `access` (`ssh`, `samba`, `webdav`, `external`), `snapshotPlan` (`hour`, `minute`, `maxSnapshots`), `subaccounts` (`homeDirectory`, `readonly`, the same access switches)). A repo adds its own machine fields by declaring `infra.fleet.machines` again; it may set `labels` from them |
| facts | `infra/<stack>/facts.json`, schema `facts-schema.nix`, written by the provider modules' `facts` output: per machine `provider`, `location`, `ipv4`, `ipv6`, `privateIpv4`, `ipv6Prefix`, `gateway6`, `serverId` (hcloud: the server's id, for a service that moves a floating address to it) (all but the first two optional); per entry `kind`, `provider`, `prefix`, `holder`; per storage box `provider`, `location`, `server`, `username` and per sub-account `server`, `username`. Addresses, logins and that one id only (never a password), no free-form keys |
| `infra.join` | read-only: `fleet`, `stacks`, `facts`, `machines`/`entries`/`storageBoxes` (`{intent, facts}`), `missing`, `errors`, `ofStack` (`machines`, `addressed`, `entries`, `storageBoxes`, `needs`). Also the stack arg `infra`; the fleet is the stack arg `fleet` |
| `checks.fleet` | fails on any `errors` (a fact for a machine not in the fleet, in the wrong stack, of another provider) |
| unclaimed objects | every fleet machine, entry and storage box of a stack must be created by a provider module that is on in that stack. One that nobody creates (a typo in `provider`, a `kind` no module makes, the module left off) fails the stack (`checks.tofu-validate-<stack>`, `plan`) with its name: it would be made nowhere, or planned away |
| `infra.hcloud` | for the stack's `provider = "hcloud"` machines and entries: servers (labels `clan`, `stack`, `machine`, `fw-<name>` per named firewall, the machine's `labels`), firewalls attached by label selector, never by id (the `nodes` firewall on every server: ICMP, SSH from `var.admin_cidrs`, `firewall.extraRules`, the stack's publicPorts; one per named firewall of the stack, on the machines that list it; one per machine with ports of its own), floating IPs, the `admin` SSH key, and the facts. `orgImage = true` boots the org NixOS image (the project's newest `org-image=nixos` snapshot per architecture); otherwise `image`, default `debian-13`. Images are never drift. Both lifecycles: for machines with `addressStack` set to this stack it allocates primary IPs `<machine>-v4`/`-v6` and writes their facts; a server stack attaches them by name. A machine whose `addressStack` is its own `stack` keeps both in one stack: its primary IPs are objects of their own, so a resize or a new server keeps them. Outside a test stack, primary and floating IPs have `prevent_destroy` and Hetzner's delete protection (`prevent_destroy` alone is gone once the object leaves the fleet). A machine's `labels` cannot set `clan`, `stack`, `machine` or `fw-*`: the firewalls select servers by them. `privateNetwork.enable` with a `range` (a /16 outside `10.0.0.0/8`) makes the site's private network: one network, its first /24 as the servers' subnet in `privateNetwork.zone`, every server attached, the assigned address as the fact `privateIpv4` (not with addresses from another stack; Hetzner's firewalls do not filter it). Hetzner picks the address once; from then on the committed fact pins it, so a server made again takes its address back. `placementGroup.enable`: one spread placement group, every server on its own host (at most 10). `deleteProtection.enable` (never in a test stack): Hetzner's delete protection on servers (with rebuild protection), primary and floating IPs, the network and storage boxes, plus `prevent_destroy` on servers and boxes. Removing an object takes two applies: name it in `deleteProtection.except` (a machine, entry or storage box; it loses both protections, the rest keep theirs) and apply, then remove it from the fleet and the list. A resize (`type`) powers a server off: `apply` takes one per plan (`plan <stack> -target=hcloud_server.<machine>`). Storage boxes: `hcloud_storage_box` with the fleet's access settings and snapshot plan, and `hcloud_storage_box_subaccount` `<box>-<sub>`; never SSH keys (a change would replace the box: keys go into its `.ssh/authorized_keys`). The admin SSH key is the first file of the repo's `infra.adminKeys.<environment>` (the one source: an infra clan's machines and deploy addresses use the same file); a repo without it hands the key in as `TF_VAR_admin_ssh_public_key`. Credentials: `HCLOUD_TOKEN`, with servers `TF_VAR_admin_cidrs`, per storage box `TF_VAR_storage_box_<box>_password` and per sub-account `TF_VAR_storage_box_<box>_<sub>_password` (`-` becomes `_`) |
| `infra.aws` | for the stack's `provider = "aws"` machines, in `region` (a machine's `location` is an availability zone): one VPC with an Amazon IPv6 block, a dual-stack subnet per zone in use, the `nodes` security group (same rules as hcloud) and one per machine with ports of its own, the `admin` key pair, and instances on the official NixOS AMI (`ami.release`). `spot = true` machines are one-time spot instances; t-family instances run with `cpuCredits = "standard"`. A machine without `ipv4` has no public IPv4; a machine with `forwards = true` has the source/destination check off. A floating `ipv6` entry is a /80 of its zone's subnet under a subnet reservation, a floating `ipv4` entry an Elastic IP; tofu never assigns either. One lifecycle only. The VPC (`vpcCidr`, default `172.21.0.0/16`) is the site's private network: each machine's address in it is the fact `privateIpv4`. Facts have no `ipv6Prefix` (AWS gives single addresses). The admin key pair comes from `infra.adminKeys` as on hcloud. Credentials: `TF_VAR_aws_access_key_id`, `TF_VAR_aws_secret_access_key`, `TF_VAR_admin_cidrs` (and `TF_VAR_admin_ssh_public_key` in a repo without `infra.adminKeys`) |
| `infra.dns.cloudflare` | `<machine>.<subdomain>.<zone>` AAAA (and A with IPv4), and the aliases, DNS-only, for the machines of this stack. The zone is only read. `infra.dns.cloudflare.records.<key>` = `{zone, name, type, content, proxied}` makes a record of any name (`proxied` off by default); it needs neither `enable` nor a fleet, so a stack can own names only. Credential: `CLOUDFLARE_API_TOKEN` (DNS edit on the zones) |

Each provider module also brings its **teardown checks** (every object
by its `stack=<stack>` label or tag; the DNS records of the stack's own
names) and its **CLI** (`cli <stack> hcloud ...`, `cli <stack> aws ...`,
`cli <stack> flarectl ...`, with the stack's credentials).
`infra.stacks.<stack>.teardownChecks` adds the repo's own.

**Environments.** `infra.stacks.<stack>.environment = "test";` puts the
stack's state under `<prefix>/test/<stack>/`, so each environment can
have its own IAM user and passphrase; its `.env.schema` reads that
environment's vault. See [Terranix design](terranix-design.md).

**Order.** `infra.stacks.<stack>.dependsOn` lists the stacks applied
before it. The stack a machine takes its addresses from is added by
itself. `legacyPackages.infraOrder` is every stack's settings in apply
order; `plan-all`, `up-all` and `down-all` follow it.

## The shell side

`devenv.yaml`:

```yaml
imports:
  - org-pkgs/devenv
  - org-pkgs/devenv/terranix
```

| Script | Does |
|---|---|
| `plan <stack>` | `init`, provider versions, a plan saved encrypted to `.tofu/<stack>/tfplan`, stamped with the config's store path, the time and the branch, and a summary from `tofu show -json` (counts per action and resource type, then every resource it destroys or replaces by address). Refuses when the stack's `facts.json` exists but its state is empty: a renamed stack, prefix or environment points at a new state, and the plan would create everything again |
| `destroy <stack>` | the same for a destroy of the whole stack |
| `apply <stack>` | applies exactly the saved plan, then `facts` (after a destroy: removes `facts.json`). Refuses on `main`, with uncommitted `.nix`, `infra/` or `flake.lock` changes, without a saved plan, with a plan of another config (the generated `config.tf.json`, so a docs commit needs no new plan), or one older than `org.terranix.planMaxAge` (30 min). On a stack that is no test stack it also refuses from a branch that lacks commits of `origin/main` (it would undo what merged since), a plan that destroys or replaces anything without `--allow-destroy` (the plan and the refusal name each object: show the owner first), and a plan that stops more than one machine at once (a resize) without `--allow-parallel` |
| `up <stack>` | test stacks: plan and apply in one step, then `facts`. Refuses on `main` and with uncommitted changes |
| `down <stack>` | test stacks: destroy in one step, then `teardown-check`, all in one approval. Allowed on any branch |
| `teardown-check <stack>` | after a destroy: the state is empty and every `infra.stacks.<stack>.teardownChecks` command prints nothing |
| `facts <stack>` | writes and stages `infra/<stack>/facts.json` |
| `tofu <stack> <args>` | a tofu command that only reads: `show`, `output`, `state list`, `state show`, `state pull`, `providers`, `graph`, `validate`, `version`, a bare `init`. Any other (`apply`, `destroy`, `import`, `state mv`/`rm`/`push`, `taint`, `force-unlock`) skips the gates above and is refused; the owner runs it with `TERRANIX_OWNER=1` |
| `cli <stack> <name> <args>` | a provider CLI of the stack's modules (`hcloud`, `aws`, `flarectl`) with its credentials, one approval. An unknown name fails before any 1Password read |
| `image-upload <stack> [arch ...]` | builds the org NixOS image from the pinned org-pkgs and uploads it to the stack's Hetzner Cloud project as a snapshot labelled `org-image=nixos` (a temporary server for a few minutes); default: the architectures the stack's `orgImage` servers use. One approval per architecture. See [NixOS cloud image](nixos-cloud-image.md) |
| `plan-all` | `plan` for every stack, in dependency order, one approval each; stops at the first failure |
| `up-all`, `down-all` | every test stack: `up` in dependency order; `down` in reverse, trying every stack even after a failure |
| `env-check [stack]` | resolves the `.env.schema`, values masked |
| `state-check [stack]` | proves the state bucket works with the repo's key, or for a stack with its environment's key under `<prefix>/<environment>`: versioning on, the prefix lists, a second create-only write is refused. Changes nothing lasting. Once per new repo and after a policy change |

Each script is one `varlock run`, so one 1Password approval. A test
cycle is `up`, the tests, `down`: two approvals (was about nine).
`plan`/`destroy` and `apply` stay for production stacks, so a person
reads the plan before it applies. varlock is a Nix package of org-pkgs
(`pkgs.varlock`, also `org.terranix.varlock` in the shell), one version
for the wrappers and the shell, no download per run.
Its plugins are pinned the same way (`pkgs.varlock-plugins`, by hash):
the org shell and the `tofu-<stack>` wrappers link them to
`.devenv/state/varlock-plugins`, and a schema names one by path,
`# @plugin(../../../.devenv/state/varlock-plugins/1password-plugin)`
from `infra/_env/<env>/`, `./.devenv/...` from the repo root. A schema
that names the npm package instead (`@plugin(@varlock/1password-plugin@2.0.6)`)
makes varlock download code at run time that then sees every secret.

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

`infra.secrets.<environment>` declares the 1Password items an
environment's tooling reads (account, vault, items by kind); the
owner's `op-bootstrap <environment>` makes the missing ones and prints
no secret. See
[op-bootstrap](#1password-items-op-bootstrap).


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

## 1Password items: op-bootstrap

A terranix repo declares the items each environment's `.env.schema`
reads, and the owner makes the missing ones with one command:

```nix
infra.secrets.prod = {
  account = "example.1password.com";
  vault = "Hetzner";
  items = {
    tofu-state-passphrase.kind = "passphrase";
    hetzner-storagebox.kind = "password";
    clan-sops-age.kind = "age-key";
    admin-cidrs = { kind = "prompt"; description = "Comma-separated CIDRs SSH is open to"; };
    aws-s3-tfstate = { kind = "key-pair-prompt"; description = "The state IAM user's access key"; };
  };
};
```

```sh
op-bootstrap prod
```

It prints no secret: generated values go through jq into `op item create`
on stdin; typed secrets are read at a hidden prompt. Items that exist are
left alone. Agents never run it (they never create items).
