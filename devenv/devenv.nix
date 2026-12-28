# The org devenv shell, imported by every external-systems repo's
# devenv.yaml (`imports: [org-pkgs/devenv]`), so every repo has the same
# commands. A repo's own devenv.nix adds languages, services and app
# processes on top. Plain devenv module: never reference flake outputs.
{
  config,
  lib,
  pkgs,
  ...
}: let
  # check.sh, then the repo's own gates. Also the pre-push hook's entry.
  checkScript = quiet "check" "^(check|flake-check): " + builtins.readFile ./check.sh + lib.concatMapStrings (command: "${command}\n") config.org.check.extraCommands;
  # quiet.sh in front of a script: no terminal on stdout (an agent, a
  # pipe, a git hook) gets the result and a log file, not the progress.
  # `keep` is the grep pattern of the lines a passed run still prints.
  quiet = name: keep: "quiet_name=${name}\nquiet_keep=${lib.escapeShellArg keep}\n" + builtins.readFile ./quiet.sh;
in {
  options.org.check.extraCommands = lib.mkOption {
    type = with lib.types; listOf str;
    default = [];
    example = ["clan vars check"];
    description = ''
      Shell commands `check` runs after the flake checks, in order; the
      first failure fails `check`. For gates that cannot run inside
      `nix flake check` (they need the network, the repo's CLI or a
      secret), such as `clan vars check` in a clan repo.
    '';
  };

  config = {
    # Editor tooling for .vscode/settings.json. languages.nix brings nixd
    # (the language server; nixf diagnostics, the same rules `fmt` runs),
    # statix and deadnix; alejandra is the formatter nixd calls.
    languages.nix.enable = true;

    # Stop gh (and other termenv tools) asking the terminal for its
    # background colour. devenv 2.3+ runs the shell inside its own PTY
    # (status line, auto-reload): it answers the cursor-position query
    # (CSI 6n) itself but forwards the OSC 11 colour query to the real
    # terminal, so the reply comes back second. termenv reads the cursor
    # reply first, decides OSC 11 is unsupported and leaves the late
    # `ESC ] 11;rgb:…` reply in the input: it prints as garbage, breaks
    # the next gh prompt ("unexpected escape sequence") and lands at the
    # shell prompt. gh skips the query when GLAMOUR_STYLE is set to a
    # real style; "dark" matches every org terminal.
    env.GLAMOUR_STYLE = "dark";

    # varlock's plugins from the store, never from npm: a repo's
    # .env.schema names them under .devenv/state/varlock-plugins
    # (pkgs/varlock-plugins). The tofu-<stack> wrappers make the same
    # link, for a run outside this shell.
    enterShell = ''
      mkdir -p "$DEVENV_STATE"
      ln -sfn ${pkgs.callPackage ../pkgs/varlock-plugins/package.nix {}} "$DEVENV_STATE/varlock-plugins"
    '';

    packages = with pkgs; [
      alejandra
      gh
      git
      jq
    ];

    scripts = {
      fmt = {
        exec = quiet "fmt" "^formatted " + ''nix fmt "$@"'';
        description = "Format and lint the repo (treefmt, org linters)";
      };
      check = {
        exec = checkScript;
        description = "Run every flake check (lint, lock sync, docs, tests) and the repo's org.check.extraCommands; fail on dangerous eval warnings. A passed tree is remembered: the pre-push hook does not check it again";
      };
      # The only way a branch reaches GitHub with the status its merge
      # needs: nothing checks it there.
      push = {
        exec = builtins.readFile ./push.sh;
        description = "check (when this tree has no passed one), git push, then post the commit status local / flake-check the ruleset requires";
      };
      sync-locks = {
        exec = ''nix run .#sync-locks'';
        description = "Pin devenv.lock to the flake.lock nixpkgs";
      };
      # Static build: no server, open result-docs/index.html straight
      # from disk (file://) in any browser.
      docs-build = {
        exec = ''nix build .#documentation -o result-docs "$@" && echo "$PWD/result-docs/index.html"'';
        description = "Build the docs site (slides embedded at slides/) to ./result-docs";
      };
      # Live previews. Ports 8981/8982 (docs.port, docs.slides.port in
      # flakeModules.docs) stay clear of the 8000/8001 that app dev servers
      # usually take.
      docs = {
        exec = ''nix run .#watch-documentation'';
        description = "Live docs preview on 127.0.0.1:8981";
      };
      slides = {
        exec = ''nix run .#serve-slides'';
        description = "Live slides preview on 127.0.0.1:8982";
      };
      # flakeModules.vmTests. Manual only: never in `checks`.
      vm-test = {
        exec = ''nix run .#vm-test -- "$@"'';
        description = "Run NixOS VM tests (vm-test --help)";
      };
      # A GitHub source a build cannot download (HTTP 429): fetched with
      # the read-only token github-public-read and added under the hash
      # the derivation expects.
      gh-prefetch = {
        exec = ''
          if [ -x /run/wrappers/bin/op ]; then export PATH="/run/wrappers/bin:$PATH"; fi
          export GH_PREFETCH_SCHEMA=${
            # The schema is in the store, so it names the pinned plugin
            # by its store path.
            pkgs.writeText "gh-prefetch.env.schema" (builtins.replaceStrings ["@VARLOCK_PLUGINS@"] ["${pkgs.callPackage ../pkgs/varlock-plugins/package.nix {}}"] (builtins.readFile ./gh-prefetch.env.schema))
          }
          export PATH="${pkgs.lib.makeBinPath [(pkgs.callPackage ../pkgs/varlock/package.nix {}) pkgs.curl pkgs.jq]}:$PATH"
          ${builtins.readFile ./gh-prefetch.sh}
        '';
        description = "gh-prefetch <source.drv>...: add a GitHub source a build cannot download (HTTP 429), fetched with the read-only token github-public-read, under the derivation's own hash";
      };
      # The clone stays on main; each PR branch gets its own worktree.
      worktree = {
        exec = builtins.readFile ./worktree.sh;
        description = "One worktree per PR branch: worktree new BRANCH | list | prune; worktree sync: every clone to origin/main";
      };
    };

    # Git hooks (cachix/git-hooks.nix, run by prek), part of every org
    # shell. devenv reads inputs from the repo's own devenv.yaml only, so
    # every repo has `git-hooks.follows: org-pkgs/git-hooks` there
    # (checks.git-hooks enforces it). Entering the shell installs the
    # hooks (fmt on commit, check on push) into the clone's hooks directory, which all its worktrees
    # share; each worktree runs its own .pre-commit-config.yaml. A repo
    # adds its own next to these (git-hooks.hooks.<name>).
    git-hooks.hooks = {
      fmt = {
        enable = true;
        name = "fmt";
        # The flake's own treefmt: fail on any change.
        entry = "nix fmt -- --ci";
        pass_filenames = false;
        stages = ["pre-commit"];
      };
      # The gate: no commit leaves the machine without a passed `check`
      # of its tree. GitHub Actions runs no check, so this is the only
      # one. A tree that already passed (`check`, then commit) costs
      # nothing. Push from inside the shell: org.check.extraCommands may
      # need its tools.
      check = {
        enable = true;
        name = "check";
        entry = "${pkgs.writeShellScript "org-check" checkScript} --if-needed";
        pass_filenames = false;
        always_run = true;
        stages = ["pre-push"];
      };
    };

    # `devenv up` serves docs and slides side by side.
    processes = {
      docs.exec = config.scripts.docs.exec;
      slides.exec = config.scripts.slides.exec;
    };

    # `devenv test`: the cheap static gates, never VMs.
    enterTest = ''
      nix fmt -- --ci
      nix build --no-link ".#checks.${pkgs.stdenv.hostPlatform.system}.lock-sync"
    '';
  };
}
