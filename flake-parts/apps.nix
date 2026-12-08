{
  self,
  lib,
  ...
}: {
  perSystem = {pkgs, ...}: {
    apps = {
      # Regenerate every committed base manifest from the pinned charts and
      # profiles (SPEC D26: inflation is an update-time act committed as
      # source). Run from the repo root; review the git diff before commit.
      update-manifests = {
        type = "app";
        meta.description = "Regenerate committed manifests from pinned charts";
        program = lib.getExe (pkgs.writeShellApplication {
          name = "update-manifests";
          runtimeInputs = [pkgs.nix pkgs.git];
          text = ''
            ${lib.concatStringsSep "\n" (lib.mapAttrsToList (name: artifact: ''
                echo "rendering ${name} -> manifests/${artifact.path}"
                out=$(nix build "${self}#${artifact.package}" --no-link --print-out-paths)
                install -Dm644 "$out" "manifests/${artifact.path}"
              '')
              self.lib.manifestArtifacts)}
            echo "done — review with: git diff manifests/"
          '';
        });
      };

      # Bump one rke2 minor to its latest upstream patch (SPEC D34): resolves
      # the newest tag for the minor, pins commit + tarball hash, extracts
      # the ldflag component versions from the tag's scripts/version.sh, and
      # resolves the Go vendor hash via the placeholder-hash build dance.
      # Usage: nix run .#update-rke2 -- 1.35   (run from the repo root)
      update-rke2 = {
        type = "app";
        meta.description = "Update one pinned RKE2 minor to its latest patch";
        program = lib.getExe (pkgs.writeShellApplication {
          name = "update-rke2";
          runtimeInputs = with pkgs; [nix git curl python3 gnugrep];
          text = builtins.readFile ../pkgs/rke2/update.sh;
        });
      };
    };
  };
}
