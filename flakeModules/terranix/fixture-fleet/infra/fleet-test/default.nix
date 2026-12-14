# The fixture fleet's stack: the org modules, one extra firewall rule.
_: {
  infra = {
    hcloud = {
      enable = true;
      firewall.extraRules = [
        {
          protocol = "udp";
          port = "10000-29999";
          description = "WireGuard";
        }
      ];
    };
    dns.cloudflare.enable = true;
  };
}
