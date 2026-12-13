# lib.terranix.mkStack: the org OpenTofu stack builder
# (flakeModules/terranix/stack.nix) bound to this flake's terranix pin.
# flakeModules.terranix uses it, so a repo with stacks declares no
# terranix input of its own.
{inputs, ...}: {
  flake.lib.terranix.mkStack = import ../flakeModules/terranix/stack.nix {
    inherit (inputs) terranix;
  };
}
