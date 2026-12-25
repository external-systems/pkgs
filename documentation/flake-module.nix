# This repo's docs: flakeModules.docs (imported through flakeModules.default
# in flake-parts/org-standard.nix), dogfooded with no mkdocs.yml and no deck
# index.html. Only what differs from the org defaults is set here.
{
  perSystem.docs = {
    repo = "pkgs";
    settings = {
      site_name = "external-systems pkgs";
      nav = [
        {Home = "index.md";}
        {"Org flake standard" = "flake-standard.md";}
        {"Docs and slides" = "docs-and-slides.md";}
        {CI = "ci.md";}
        {"VM tests" = "vm-tests.md";}
        {Python = "python.md";}
        {Terranix = "terranix.md";}
        {"Clan repos" = "clan.md";}
        {"Terranix design" = "terranix-design.md";}
        {"NixOS image for Hetzner Cloud" = "nixos-cloud-image.md";}
        {"Cilium profiles" = "cilium.md";}
        {"Kubernetes artifacts" = "kubernetes-artifacts.md";}
        {"Ingress artifacts" = "ingress-artifacts.md";}
      ];
    };
  };
}
