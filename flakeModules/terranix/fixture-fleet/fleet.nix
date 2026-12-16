# A fleet for pkgs' own check (flake-parts/org-standard.nix):
#   fleet-test      one lifecycle on hcloud: two machines (one
#                   IPv6-only), an alias, a floating entry, and an extra
#                   field (`role`) the check's extension makes a label
#   prod-addresses  the addresses of fx-p0 and the entry `front`
#   prod-servers    the server of fx-p0, which attaches them
#   aws-test        two spot machines on AWS (one IPv6-only)
{
  meta.name = "fixture";
  dns = {
    zone = "example.org";
    aliases.www = "fx-m0";
  };
  stacks.fleet-test.publicPorts.tcp = ["443"];
  machines = {
    fx-m0 = {
      provider = "hcloud";
      stack = "fleet-test";
      location = "hel1";
      type = "cpx22";
      ipv4 = true;
      role = "server";
      publicPorts.udp = ["3478"];
    };
    fx-w0 = {
      provider = "hcloud";
      stack = "fleet-test";
      location = "hel1";
      type = "cax11";
      arch = "aarch64";
      role = "agent";
    };
    fx-p0 = {
      provider = "hcloud";
      stack = "prod-servers";
      addressStack = "prod-addresses";
      location = "fsn1";
      type = "cpx22";
      ipv4 = true;
      role = "server";
    };
    fx-a0 = {
      provider = "aws";
      stack = "aws-test";
      location = "eu-west-3b";
      type = "t4g.small";
      arch = "aarch64";
      ipv4 = true;
      spot = true;
      forwards = true;
      role = "agent";
      publicPorts.tcp = ["8443"];
    };
    fx-a1 = {
      provider = "aws";
      stack = "aws-test";
      location = "eu-west-3a";
      type = "t4g.small";
      arch = "aarch64";
      spot = true;
      role = "agent";
    };
  };
  entries = {
    edge = {
      provider = "hcloud";
      stack = "fleet-test";
      kind = "floating";
      family = "ipv6";
      location = "hel1";
    };
    aws-edge = {
      provider = "aws";
      stack = "aws-test";
      kind = "floating";
      family = "ipv6";
      location = "eu-west-3b";
    };
    aws-edge4 = {
      provider = "aws";
      stack = "aws-test";
      kind = "floating";
      family = "ipv4";
      location = "eu-west-3b";
    };
    front = {
      provider = "hcloud";
      stack = "prod-addresses";
      kind = "floating";
      family = "ipv4";
      location = "fsn1";
    };
  };
}
