# The join of intent (infra.fleet) and facts (infra/<stack>/facts.json,
# checked against ./facts-schema.nix). flakeModules.terranix exposes it
# as the read-only option `infra.join` and as the module arg `infra` of
# every stack; `checks.fleet` fails on any of its errors.
#
#   fleet     the evaluated infra.fleet
#   stacks    every stack the fleet names
#   facts     per stack, its evaluated facts.json; stacks not yet
#             applied are absent
#   machines  per fleet machine: { intent, facts } (facts null until
#             the apply of the stack that owns its addresses)
#   entries   the same per entry
#   missing   fleet machines and entries without facts yet
#   errors    every mismatch between fleet and facts
#   ofStack   stack -> what it creates:
#               machines   servers (machine.stack)
#               addressed  machines whose addresses it owns
#                          (machine.addressStack, else machine.stack)
#               entries    entry addresses
#               needs      the other stacks it reads addresses from
{
  lib,
  # The evaluated infra.fleet.
  fleet,
  # The repo's infra/ directory (a path or a store path string).
  root,
  # The stacks that exist (infra/<stack>/default.nix); null: unchecked.
  known ? null,
}: let
  addressStackOf = m:
    if m.addressStack != null
    then m.addressStack
    else m.stack;

  # Where the facts of one kind of object are written.
  factsStackOf = {
    machines = addressStackOf;
    entries = e: e.stack;
  };

  stacks = lib.unique (
    lib.attrNames fleet.stacks
    ++ lib.concatMap (m: [m.stack (addressStackOf m)]) (lib.attrValues fleet.machines)
    ++ map (e: e.stack) (lib.attrValues fleet.entries)
  );

  factsFile = stack: "${root}/${stack}/facts.json";

  facts = lib.genAttrs (lib.filter (stack: builtins.pathExists (factsFile stack)) stacks) (stack:
    (lib.evalModules {
      modules = [
        ./facts-schema.nix
        {
          _file = factsFile stack;
          config = lib.importJSON (factsFile stack);
        }
      ];
    })
    .config);

  # One kind of object (machines or entries) of one stack's facts,
  # checked against the fleet.
  factErrors = kind: stack: stackFacts:
    lib.concatLists (lib.mapAttrsToList (
        name: fact: let
          intent = fleet.${kind}.${name} or null;
          owner = factsStackOf.${kind} intent;
        in
          if intent == null
          then ["infra/${stack}/facts.json: ${kind}.${name} is not in infra.fleet"]
          else
            lib.optional (owner != stack) "infra/${stack}/facts.json: ${kind}.${name} gets its facts from stack ${owner} in infra.fleet"
            ++ lib.optional (fact.provider != intent.provider) "infra/${stack}/facts.json: ${kind}.${name} has provider ${fact.provider}, infra.fleet says ${intent.provider}"
      )
      stackFacts.${kind});

  unknownStacks =
    lib.optionals (known != null)
    (map (stack: "infra.fleet names stack ${stack}, but there is no infra/${stack}/default.nix") (lib.subtractLists known stacks));

  factsOf = kind: name: facts.${factsStackOf.${kind} fleet.${kind}.${name}}.${kind}.${name} or null;

  joined = kind:
    lib.mapAttrs (name: intent: {
      inherit intent;
      facts = factsOf kind name;
    })
    fleet.${kind};

  missingOf = kind: map (name: "${kind}.${name}") (lib.filter (name: factsOf kind name == null) (lib.attrNames fleet.${kind}));
in {
  inherit fleet facts stacks;

  machines = joined "machines";
  entries = joined "entries";

  missing = missingOf "machines" ++ missingOf "entries";

  errors =
    unknownStacks
    ++ lib.concatLists (lib.mapAttrsToList (stack: stackFacts: factErrors "machines" stack stackFacts ++ factErrors "entries" stack stackFacts) facts);

  ofStack = stack: let
    machines = lib.filterAttrs (_: m: m.stack == stack) fleet.machines;
  in {
    inherit machines;
    addressed = lib.filterAttrs (_: m: addressStackOf m == stack) fleet.machines;
    entries = lib.filterAttrs (_: e: e.stack == stack) fleet.entries;
    needs = lib.unique (lib.filter (s: s != stack) (map addressStackOf (lib.attrValues machines)));
  };
}
