# The join of intent (infra.fleet) and facts (infra/<stack>/facts.json,
# checked against ./facts-schema.nix). flakeModules.terranix exposes it
# as `flake.lib.infra` and as the module arg `infra` of every stack;
# `checks.fleet` fails on any of its errors.
#
#   fleet     the evaluated infra.fleet
#   facts     per stack, its evaluated facts.json; stacks not yet
#             applied are absent
#   machines  per fleet machine: { intent, facts } (facts null until
#             its stack's apply)
#   entries   the same per entry
#   missing   fleet machines and entries without facts yet
#   errors    every mismatch between fleet and facts
#   ofStack   stack -> { machines, entries } of the fleet it creates
{
  lib,
  # The evaluated infra.fleet.
  fleet,
  # The repo's infra/ directory (a path or a store path string).
  root,
}: let
  factsFile = stack: "${root}/${stack}/facts.json";

  facts = lib.mapAttrs (stack: _:
    (lib.evalModules {
      modules = [
        ./facts-schema.nix
        {
          _file = factsFile stack;
          config = lib.importJSON (factsFile stack);
        }
      ];
    })
    .config) (
    lib.filterAttrs (stack: _: builtins.pathExists (factsFile stack)) fleet.stacks
  );

  # One kind of object (machines or entries) of one stack's facts,
  # checked against the fleet.
  factErrors = kind: stack: stackFacts:
    lib.concatLists (lib.mapAttrsToList (
        name: fact: let
          intent = fleet.${kind}.${name} or null;
        in
          if intent == null
          then ["infra/${stack}/facts.json: ${kind}.${name} is not in infra.fleet"]
          else
            lib.optional (intent.stack != stack) "infra/${stack}/facts.json: ${kind}.${name} belongs to stack ${intent.stack} in infra.fleet"
            ++ lib.optional (fact.provider != fleet.stacks.${stack}.provider) "infra/${stack}/facts.json: ${kind}.${name} has provider ${fact.provider}, the stack's is ${fleet.stacks.${stack}.provider}"
      )
      stackFacts.${kind});

  unknownStack = kind:
    lib.mapAttrsToList (name: intent: "infra.fleet: ${kind}.${name} names stack ${intent.stack}, which infra.fleet.stacks does not declare") (
      lib.filterAttrs (_: intent: !(fleet.stacks ? ${intent.stack})) fleet.${kind}
    );

  factsOf = kind: name: let
    inherit (fleet.${kind}.${name}) stack;
  in
    facts.${stack}.${kind}.${name} or null;

  joined = kind:
    lib.mapAttrs (name: intent: {
      inherit intent;
      facts = factsOf kind name;
    })
    fleet.${kind};

  missingOf = kind: map (name: "${kind}.${name}") (lib.filter (name: factsOf kind name == null) (lib.attrNames fleet.${kind}));
in {
  inherit fleet facts;

  machines = joined "machines";
  entries = joined "entries";

  missing = missingOf "machines" ++ missingOf "entries";

  errors =
    unknownStack "machines"
    ++ unknownStack "entries"
    ++ lib.concatLists (lib.mapAttrsToList (stack: stackFacts: factErrors "machines" stack stackFacts ++ factErrors "entries" stack stackFacts) facts);

  ofStack = stack: {
    machines = lib.filterAttrs (_: m: m.stack == stack) fleet.machines;
    entries = lib.filterAttrs (_: e: e.stack == stack) fleet.entries;
  };
}
