# Public names in Cloudflare for this stack's machines:
# `infra.dns.cloudflare.enable = true;` next to the provider module that
# creates them (it sets infra.addresses). The stack owns the records of
# its own machines, so its destroy removes them with the servers.
#   <machine>.<subdomain>.<zone>   AAAA, and A when the machine has IPv4
#   <alias>.<subdomain>.<zone>     the same for an alias whose machine
#                                  is in this stack
# DNS-only (proxied = false). The zone itself is only read.
# Credential: CLOUDFLARE_API_TOKEN (DNS edit on the zone, nothing else).
{
  config,
  lib,
  pkgs,
  stack,
  fleet,
  ...
}: let
  cfg = config.infra.dns.cloudflare;
  inherit (config.infra) addresses;

  dns = fleet.dns or {};
  domain = "${dns.subdomain}.${dns.zone}";

  recordsFor = name: machine: let
    address = addresses.${machine};
    base = {
      zone_id = "\${data.cloudflare_zone.zone.zone_id}";
      name = "${name}.${domain}";
      inherit (cfg) ttl;
      proxied = false;
      comment = "${fleet.meta.name} (${stack}): ${machine}, managed by tofu";
    };
  in
    lib.optionalAttrs (address.ipv6 != null) {
      "${name}-aaaa" =
        base
        // {
          type = "AAAA";
          content = address.ipv6;
        };
    }
    // lib.optionalAttrs (address.ipv4 != null) {
      "${name}-a" =
        base
        // {
          type = "A";
          content = address.ipv4;
        };
    };

  records =
    lib.attrNames addresses
    ++ lib.attrNames (lib.filterAttrs (_: machine: addresses ? ${machine}) dns.aliases);
  # The stack's own names, as one grep pattern: another stack's records
  # under the same domain are not this stack's leftovers.
  ownNames = "(^|[^a-z0-9-])(${lib.concatStringsSep "|" records})${lib.escapeRegex ".${domain}"}";

  flarectl = "${pkgs.flarectl}/bin/flarectl";
in {
  options.infra.dns.cloudflare = {
    enable = lib.mkEnableOption "Cloudflare DNS records for this stack's machines (infra.fleet.dns)";
    ttl = lib.mkOption {
      type = lib.types.ints.positive;
      default = 300;
      description = "TTL of every record.";
    };
  };

  config = lib.mkIf cfg.enable {
    terraform.required_providers.cloudflare = {
      source = "cloudflare/cloudflare";
      version = "~> 5.0";
    };

    assertions = [
      {
        assertion = fleet != null && dns.zone or null != null;
        message = "stack ${stack}: infra.dns.cloudflare needs infra.fleet.dns.zone";
      }
    ];

    # CLOUDFLARE_API_TOKEN, read by the provider.
    provider.cloudflare = {};

    data.cloudflare_zone.zone.filter.name = dns.zone;

    resource.cloudflare_dns_record =
      lib.concatMapAttrs recordsFor (lib.mapAttrs (name: _: name) addresses)
      // lib.concatMapAttrs recordsFor (lib.filterAttrs (_: machine: addresses ? ${machine}) dns.aliases);

    infra = {
      env = ["CLOUDFLARE_API_TOKEN"];
      # A record of one of this stack's names. flarectl reads
      # CF_API_TOKEN, the provider CLOUDFLARE_API_TOKEN.
      teardownChecks.dns = ''CF_API_TOKEN="$CLOUDFLARE_API_TOKEN" ${flarectl} dns list --zone ${lib.escapeShellArg dns.zone} | grep -E ${lib.escapeShellArg ownNames} || true'';
      cli.flarectl = ''${pkgs.coreutils}/bin/env CF_API_TOKEN="$CLOUDFLARE_API_TOKEN" ${flarectl}'';
    };
  };
}
