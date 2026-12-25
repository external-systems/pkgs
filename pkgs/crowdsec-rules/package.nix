# CrowdSec's detection rules for an entry machine, from pinned sources:
# the hub's Traefik collection with everything it names, and the data
# files the rules read. `cscli hub update` and `cscli ... install` fetch
# both from the network at every start; with this package the engine
# fetches nothing. The rules sit in the configuration directory as plain
# files, which CrowdSec calls local items: it needs no hub index.
{
  lib,
  fetchFromGitHub,
  python3,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation {
  pname = "crowdsec-rules";
  version = "0-unstable-2026-12-25";

  # The two move together: a rule may read a data file that is new.
  src = fetchFromGitHub {
    owner = "crowdsecurity";
    repo = "hub";
    rev = "80f270b473ac02a8e1e96e021a44fa4aa8cb33a2";
    hash = "sha256-9C9Y6Sllb8z66nKwI2W4y7pqDln+rbn8Wg0t5U+nBms=";
  };

  # What https://hub-data.crowdsec.net serves.
  data = fetchFromGitHub {
    owner = "crowdsecurity";
    repo = "sec-lists";
    rev = "52520915b6b6c5d2c946a7c7b2a0d9834edb6928";
    hash = "sha256-gMWQKS22sIQu72VNPwXS0pytg0qn/RDOHh8I8UY2Sq4=";
  };

  # `syslog-logs` also names the program of a line that is not syslog:
  # without it no parser takes a Traefik line. `dateparse-enrich` gives a
  # line its own time.
  roots = [
    "collections:crowdsecurity/traefik"
    "parsers:crowdsecurity/syslog-logs"
    "parsers:crowdsecurity/dateparse-enrich"
  ];

  nativeBuildInputs = [(python3.withPackages (ps: [ps.pyyaml]))];
  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    python3 ${./collect.py} "$src" "$data" "$out" $roots
    runHook postInstall
  '';

  # `$out/config/{parsers,scenarios,contexts,...}` and `$out/data`.
  meta = {
    description = "CrowdSec's hub rules for Traefik with their data files, pinned";
    homepage = "https://github.com/crowdsecurity/hub";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
}
