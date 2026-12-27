# Public names in Cloudflare for this stack's machines:
# `infra.dns.cloudflare.enable = true;` next to the provider module that
# creates them (it sets infra.addresses). The stack owns the records of
# its own machines, so its destroy removes them with the servers.
#   <machine>.<subdomain>.<zone>   AAAA, and A when the machine has IPv4
#   <alias>.<subdomain>.<zone>     the same for an alias whose machine
#                                  is in this stack
# DNS-only (proxied = false). The zone itself is only read.
# `infra.dns.cloudflare.records` makes records of any name in any zone,
# with or without `enable`, for a stack that owns names and no machine.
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
  managed = "managed by tofu";

  recordsFor = name: machine: let
    address = addresses.${machine};
    base = {
      zone_id = "\${data.cloudflare_zone.zone.zone_id}";
      name = "${name}.${domain}";
      inherit (cfg) ttl;
      proxied = false;
      comment = "${fleet.meta.name} (${stack}): ${machine}, ${managed}";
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

  # The free records, by zone.
  zones = lib.unique (lib.mapAttrsToList (_: record: record.zone) cfg.records);
  zoneKey = zone: "records-${lib.replaceStrings ["."] ["-"] zone}";
  namesIn = zone: map (record: record.name) (lib.filter (record: record.zone == zone) (lib.attrValues cfg.records));
  outside = lib.attrNames (lib.filterAttrs (_: record: record.name != record.zone && !lib.hasSuffix ".${record.zone}" record.name) cfg.records);
in {
  options.infra.dns.cloudflare = {
    enable = lib.mkEnableOption "Cloudflare DNS records for this stack's machines (infra.fleet.dns)";
    ttl = lib.mkOption {
      type = lib.types.ints.positive;
      default = 300;
      description = "TTL of every record. A proxied one has Cloudflare's automatic TTL.";
    };
    records = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        options = {
          zone = lib.mkOption {
            type = lib.types.str;
            example = "example.org";
            description = "The Cloudflare zone, only read.";
          };
          name = lib.mkOption {
            type = lib.types.str;
            example = "vpn.example.org";
            description = "The full name, in the zone.";
          };
          type = lib.mkOption {
            type = lib.types.enum ["A" "AAAA" "CNAME" "TXT"];
            description = "The record's type.";
          };
          content = lib.mkOption {
            type = lib.types.str;
            description = "The address, name or text, or a tofu expression.";
          };
          proxied = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "Whether Cloudflare's proxy answers for the name. Off: DNS only.";
          };
        };
      });
      default = {};
      description = "Records of any name, by resource name. They need no `enable` and no fleet.";
    };
  };

  config = lib.mkMerge [
    (lib.mkIf (cfg.enable || cfg.records != {}) {
      terraform.required_providers.cloudflare = {
        source = "cloudflare/cloudflare";
        version = "~> 5.0";
      };

      # CLOUDFLARE_API_TOKEN, read by the provider.
      provider.cloudflare = {};

      infra = {
        env = ["CLOUDFLARE_API_TOKEN"];
        # flarectl reads CF_API_TOKEN, the provider CLOUDFLARE_API_TOKEN.
        cli.flarectl = ''${pkgs.coreutils}/bin/env CF_API_TOKEN="$CLOUDFLARE_API_TOKEN" ${flarectl}'';
      };
    })
    (lib.mkIf (cfg.records != {}) {
      assertions = [
        {
          assertion = outside == [];
          message = "stack ${stack}: infra.dns.cloudflare.records outside their zone: ${lib.concatStringsSep ", " outside}";
        }
      ];

      data.cloudflare_zone = lib.listToAttrs (map (zone: lib.nameValuePair (zoneKey zone) {filter.name = zone;}) zones);

      resource.cloudflare_dns_record =
        lib.mapAttrs (_: record: {
          zone_id = "\${data.cloudflare_zone.${zoneKey record.zone}.zone_id}";
          inherit (record) name type content proxied;
          # Cloudflare takes 1 (automatic) only for a proxied record.
          ttl =
            if record.proxied
            then 1
            else cfg.ttl;
          comment = "stack ${stack}, ${managed}";
        })
        cfg.records;

      # A record of one of the names, whoever made it.
      infra.teardownChecks = lib.listToAttrs (map (zone:
          lib.nameValuePair (zoneKey zone) ''CF_API_TOKEN="$CLOUDFLARE_API_TOKEN" ${flarectl} dns list --zone ${lib.escapeShellArg zone} | grep -E ${lib.escapeShellArg "(^|[^a-z0-9.-])(${lib.concatMapStringsSep "|" lib.escapeRegex (lib.unique (namesIn zone))})([^a-z0-9.-]|$)"} || true'')
        zones);
    })
    (lib.mkIf cfg.enable {
      assertions = [
        {
          assertion = fleet != null && dns.zone or null != null;
          message = "stack ${stack}: infra.dns.cloudflare needs infra.fleet.dns.zone";
        }
      ];

      data.cloudflare_zone.zone.filter.name = dns.zone;

      resource.cloudflare_dns_record =
        lib.concatMapAttrs recordsFor (lib.mapAttrs (name: _: name) addresses)
        // lib.concatMapAttrs recordsFor (lib.filterAttrs (_: machine: addresses ? ${machine}) dns.aliases);

      # A record of one of this stack's names.
      infra.teardownChecks.dns = ''CF_API_TOKEN="$CLOUDFLARE_API_TOKEN" ${flarectl} dns list --zone ${lib.escapeShellArg dns.zone} | grep -E ${lib.escapeShellArg ownNames} || true'';
    })
  ];
}
