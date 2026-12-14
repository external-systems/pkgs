# A fleet for pkgs' own check (flake-parts/org-standard.nix): two
# machines (one IPv6-only), an alias, a floating entry and an extra
# field (`role`) the check's extension turns into a label.
{
  meta.name = "fixture";
  dns = {
    zone = "example.org";
    aliases.www = "fx-m0";
  };
  stacks.fleet-test = {
    provider = "hcloud";
    publicPorts.tcp = ["443"];
  };
  machines = {
    fx-m0 = {
      stack = "fleet-test";
      location = "hel1";
      type = "cpx22";
      ipv4 = true;
      role = "server";
      publicPorts.udp = ["3478"];
    };
    fx-w0 = {
      stack = "fleet-test";
      location = "hel1";
      type = "cpx22";
      role = "agent";
    };
  };
  entries.edge = {
    stack = "fleet-test";
    kind = "floating";
    family = "ipv6";
    location = "hel1";
  };
}
