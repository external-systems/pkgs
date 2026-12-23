# lvmd (pkgs/lvmd, overlays.kubernetes): TopoLVM's lvmd for hosts that run
# it as a systemd service. The check runs the binary and holds its version
# to the pinned TopoLVM chart's app version: the node plugin in the image
# and the host's lvmd speak one gRPC protocol and are released together.
{
  self,
  lib,
  ...
}: {
  perSystem = {
    pkgs,
    self',
    ...
  }: {
    checks.lvmd-version =
      pkgs.runCommand "lvmd-version" {
        lvmd = lib.getExe self'.packages.lvmd;
        want = self.lib.topolvm.appVersion;
      } ''
        "$lvmd" --help > /dev/null
        got="$("$lvmd" --version)"
        if [ "$got" != "lvmd version $want" ]; then
          echo "packages.lvmd says '$got'; the TopoLVM chart's app version is $want (pkgs/lvmd/package.nix, pkgs/topolvm/releases/)" >&2
          exit 1
        fi
        touch $out
      '';
  };
}
