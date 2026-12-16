# The fixture fleet's test stack: the org modules, one extra firewall
# rule, the org image.
_: {
  infra = {
    hcloud = {
      enable = true;
      orgImage = true;
      privateNetwork = {
        enable = true;
        range = "172.20.0.0/16";
      };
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
