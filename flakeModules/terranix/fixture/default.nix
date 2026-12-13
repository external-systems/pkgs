# A one-resource stack for pkgs' own check (flake-parts/org-standard.nix):
# providers inferred from required_providers, the `stack` arg, facts.
{stack, ...}: {
  terraform.required_providers.hcloud = {
    source = "hetznercloud/hcloud";
    version = "~> 1.70";
  };

  resource.hcloud_ssh_key.admin = {
    name = "${stack}-admin";
    public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFixtureFixtureFixtureFixtureFixtureFixture00 fixture";
  };

  infra.facts.keyId = "\${hcloud_ssh_key.admin.id}";
}
