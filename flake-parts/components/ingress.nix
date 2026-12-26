# What an entry machine runs besides nixpkgs' own packages, and the named
# range sets its firewall admits (clanServices specs/ingress.md).
{
  self,
  lib,
  ...
}: {
  # Published ranges by name: `ipSets.<name>.{ipv4,ipv6}`. Pinned: a
  # change arrives by `nix run .#update-ip-sets`, a PR and a deploy, never
  # at run time.
  flake.lib.ipSets.cloudflare = lib.importJSON ../../pkgs/ip-sets/cloudflare.json;

  perSystem = {
    pkgs,
    self',
    ...
  }: {
    apps.update-ip-sets = {
      type = "app";
      meta.description = "Update the pinned public IP range sets";
      program = lib.getExe (pkgs.writeShellApplication {
        name = "update-ip-sets";
        runtimeInputs = with pkgs; [coreutils curl jq];
        text = builtins.readFile ../../pkgs/ip-sets/update.sh;
      });
    };

    checks = {
      # Every entry is a network of its family with no host bits, and no
      # set admits everything.
      ip-sets =
        pkgs.runCommand "ip-sets" {
          nativeBuildInputs = [pkgs.python3];
          sets = builtins.toJSON self.lib.ipSets;
          passAsFile = ["sets"];
        } ''
          python3 - "$setsPath" <<'PY'
          import ipaddress, json, sys
          for name, families in json.load(open(sys.argv[1])).items():
              assert set(families) == {"ipv4", "ipv6"}, name
              for family, kind in (("ipv4", ipaddress.IPv4Network), ("ipv6", ipaddress.IPv6Network)):
                  assert families[family], f"{name}: no {family}"
                  for cidr in families[family]:
                      assert kind(cidr).prefixlen >= 8, f"{name}: {cidr} is too wide"
          PY
          touch $out
        '';

      # The binary, the package and the CRDs are one Traefik release.
      traefik-version =
        pkgs.runCommand "traefik-version" {
          traefik = lib.getExe self'.packages.traefik;
          crds = self.lib.traefik-crds.default;
        } ''
          got="$("$traefik" version | sed -nE 's/^Version:[[:space:]]+//p')"
          if [ "$got" != "$crds" ]; then
            echo "packages.traefik is '$got', pkgs/traefik-crds is $crds: bump both" >&2
            exit 1
          fi
          touch $out
        '';

      # The Go tests of the providers our patch changes, upstream's and ours.
      traefik-secret-namespaces = self'.packages.traefik.overrideAttrs {
        outputs = ["out"];
        buildPhase = ''
          runHook preBuild
          go test ./pkg/provider/kubernetes/crd/ ./pkg/provider/kubernetes/gateway/
          runHook postBuild
        '';
        doCheck = false;
        installPhase = "touch $out";
        postInstall = "";
        doInstallCheck = false;
      };

      # The engine takes every rule and its data, offline, and a scan of
      # Traefik's log raises an alert.
      crowdsec-rules = pkgs.runCommand "crowdsec-rules-check" {
        nativeBuildInputs = [pkgs.crowdsec];
        rules = self'.packages.crowdsec-rules;
        patterns = "${pkgs.crowdsec}/share/crowdsec/config/patterns";
      } (builtins.readFile ../../pkgs/crowdsec-rules/check.sh);

      # Traefik loads the plugin from the package, offline, and its bans act.
      # Traefik interprets the source, so the Go tests of the package say
      # little: what compiled Go takes can panic there.
      traefik-plugin-crowdsec-bouncer =
        pkgs.runCommand "traefik-plugin-crowdsec-bouncer-check" {
          nativeBuildInputs = [self'.packages.traefik pkgs.curl pkgs.python3];
          plugin = self'.packages.traefik-plugin-crowdsec-bouncer;
          inherit (self'.packages.traefik-plugin-crowdsec-bouncer) moduleName;
        } (builtins.readFile ../../pkgs/traefik-plugin-crowdsec-bouncer/check.sh);
    };
  };
}
