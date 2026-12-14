# lib.terranix: the org OpenTofu stack builder mkStack
# (flakeModules/terranix/stack.nix) bound to this flake's terranix pin,
# the fleet and facts schemas and mkJoin (flakeModules/terranix/join.nix:
# {lib, fleet, root} -> the join).
# flakeModules.terranix uses it, so a repo with stacks declares no
# terranix input of its own.
{inputs, ...}: {
  flake.lib.terranix = {
    mkStack = import ../flakeModules/terranix/stack.nix {
      inherit (inputs) terranix;
    };
    mkJoin = import ../flakeModules/terranix/join.nix;
    fleetSchema = ../flakeModules/terranix/fleet-schema.nix;
    factsSchema = ../flakeModules/terranix/facts-schema.nix;
  };
}
