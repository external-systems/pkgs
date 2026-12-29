# pkgs/headscale_0_30 and nixosModules.headscale_0_30 with the pinned
# Tailscale: machines join with keys that carry a tag, and the policy
# decides who reaches what.
#
#   a key that works once   joins one machine; a second one is refused
#   the policy              web reaches db on its one port and on
#                           protocol 41, nothing else; db reaches web
#                           on protocol 41 only
{
  self,
  pkgs,
  ...
}: {
  name = "headscale";

  nodes = let
    peer.imports = [self.lib.headscaleTestkit.peer];
  in {
    headscale = {
      imports = [self.lib.headscaleTestkit.server];
      services.headscale.settings.policy = {
        mode = "file";
        path = builtins.toFile "policy.json" (builtins.toJSON {
          tagOwners = {
            "tag:web" = [];
            "tag:db" = [];
          };
          grants = [
            {
              src = ["tag:web"];
              dst = ["tag:db"];
              ip = ["tcp:5432" "41:*"];
            }
            {
              # Tailscale tracks no connections of protocol 41
              src = ["tag:db"];
              dst = ["tag:web"];
              ip = ["41:*"];
            }
          ];
        });
      };
    };
    web = peer;
    db = peer;
    late = peer;
  };

  testScript = ''
    start_all()
    headscale.wait_for_unit("headscale.service")
    for m in [web, db, late]:
        m.wait_for_unit("tailscaled.service")

    once = headscale.succeed("headscale auth keys create tag:web --expiry 1h").strip()
    web.succeed(f"hs-join {once}")
    db.succeed("hs-join " + headscale.succeed("hs-authkey tag:db").strip())

    with subtest("a key that works once refuses a second machine"):
        late.fail(f"timeout 20 hs-join {once}")

    address = db.succeed("tailscale ip -4").strip()
    back = web.succeed("tailscale ip -4").strip()
    for m, ports in [(db, [5432, 5433]), (web, [5432])]:
        m.succeed("systemctl stop firewall.service")
        for port in ports:
            m.succeed(f"systemd-run --unit=listen-{port} ${pkgs.python3}/bin/python3 -m http.server --bind :: {port}")
            m.wait_for_open_port(port)

    with subtest("the policy allows one port, one way"):
        web.wait_until_succeeds(f"curl -sf -m 3 -o /dev/null http://{address}:5432/", timeout=60)
        web.fail(f"curl -sf -m 3 -o /dev/null http://{address}:5433/")
        db.fail(f"curl -sf -m 3 -o /dev/null http://{back}:5432/")

    with subtest("IPv6 in the tailnet, and protocol 41 through the policy"):
        address6 = db.succeed("tailscale ip -6").strip()
        back6 = web.succeed("tailscale ip -6").strip()
        web.succeed(f"curl -sf -m 3 -o /dev/null 'http://[{address6}]:5432/'")
        # "encaplimit none": the default adds a header of its own, and the
        # packet is then no longer protocol 41 to the policy
        for m, local, remote, inner in [(web, back6, address6, 1), (db, address6, back6, 2)]:
            m.succeed(f"ip -6 tunnel add t0 mode ip6ip6 local {local} remote {remote} encaplimit none && ip link set t0 up && ip a add fd00:1::{inner}/64 dev t0 nodad")
        web.wait_until_succeeds("ping -c 1 -W 2 fd00:1::2", timeout=30)
  '';
}
