# Org flake standard, exported once so every external-systems repo imports
# it instead of copying it. The modules are bound to THIS flake's inputs
# (treefmt-nix, reveal-js), so a consumer declares no dev input and needs
# no dev/flake.nix: one org-pkgs input brings formatting, docs and slides.
{
  inputs,
  flake-parts-lib,
  ...
}: let
  bind = file: flake-parts-lib.importApply file {orgInputs = inputs;};
in {
  imports = [inputs.flake-parts.flakeModules.flakeModules];

  flake = {
    flakeModules = {
      # Org linters as treefmt programs: formatter + checks.treefmt.
      treefmt = bind ../flakeModules/treefmt.nix;
      # MkDocs site + reveal.js deck: packages.documentation/slides and
      # the live-preview apps.
      docs = bind ../flakeModules/docs.nix;
      # NixOS VM tests from vm-tests/*.nix: legacyPackages.vmTests, the
      # vm-test runner and eval-only checks. Never boots a VM in checks.
      vmTests = bind ../flakeModules/vm-tests.nix;
      # uv2nix for repos with pyproject.toml + uv.lock: packages, apps,
      # checks (pytest, ty, uv-lock, version), ruff in treefmt and a
      # vm-test, versioned <major>.<minor>.<commit count>.
      python = bind ../flakeModules/python.nix;
      # terranix + OpenTofu for repos with infra/<stack>/default.nix:
      # tofu-<stack> wrappers (credentials through varlock), offline
      # validate checks, state backend + encryption, state-check.
      terranix = bind ../flakeModules/terranix.nix;
      # Clan repos (home, infra clans): packages.clan-cli at the repo's
      # clan-core pin, checks.clan-core-pin (the clan-core clanServices
      # tests) and checks.machine-<name> (org.clan.machineChecks).
      # Not in default: only clan repos import it.
      clan = ../flakeModules/clan.nix;
      # Infra clans: the clan inventory and machines from the fleet and
      # facts (infra.join), deploy addresses naming the admin key per
      # environment, the provider's NixOS module. Brings `clan`.
      infra-clan = bind ../flakeModules/infra-clan.nix;
      # treefmt + docs + vmTests + python + terranix + checks.lock-sync + apps.sync-locks +
      # docs as checks: the one import every repo's flake.nix needs
      # (inputs.org-pkgs.flakeModules.default).
      default = bind ../flakeModules/dev.nix;
      # Old name for default; remove once no repo imports it.
      dev = bind ../flakeModules/dev.nix;
    };

    # `nix flake init -t github:external-systems/pkgs`
    templates.default = {
      path = ../templates/default;
      description = "external-systems repo: flake on org-pkgs, devenv shell, docs and slides";
      welcomeText = ''
        # New external-systems repo

        Set the description in flake.nix and the CHANGE MEs in
        flake-parts/docs.nix, then lock everything:

            git init && git add -A
            nix flake lock && devenv update
            nix run .#sync-locks
            devenv allow          # auto-activation (needs `devenv hook`)
            check                 # nix flake check, inside the shell
            push                  # instead of git push: posts the status
            devenv up             # live docs :8981 and slides :8982

        Then on GitHub: Settings > Pages > Source: GitHub Actions, and
        apply the branch ruleset (required status "local / flake-check",
        posted by `push`):

            gh api -X POST repos/external-systems/<repo>/rulesets \
              --input .github/rulesets/default.json

        AGENTS.md describes the layout for coding agents.
      '';
    };
  };
}
