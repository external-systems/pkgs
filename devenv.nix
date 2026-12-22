# pkgs' additions to the org shell (./devenv). Maintainer apps stay flake
# apps (nix run .#update-rke2, .#update-manifests); see README.
{pkgs, ...}: {
  # Before a PR here merges: this tree as the org-pkgs of every org repo
  # cloned next to it.
  scripts.check-consumers = {
    exec = ''
      export PATH="${pkgs.lib.makeBinPath [pkgs.jq pkgs.diffutils]}:$PATH"
      ${builtins.readFile ./devenv/check-consumers.sh}
    '';
    description = "check-consumers [--eval-only] [repo...]: this tree as the org-pkgs of the org repos cloned next to it: each repo's check, and each stack's generated config against the repo's lock";
  };
}
