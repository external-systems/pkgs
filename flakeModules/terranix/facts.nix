# Opt-in facts: a stack sets `infra.facts` to what its consumers need
# (addresses, ids), and gets one OpenTofu output `facts`. The devenv
# script `facts <stack>` writes it to infra/<stack>/facts.json for the
# repo to commit. The shape is the repo's business; this module only
# guarantees it is not sensitive: tofu refuses to build a non-sensitive
# output from a secret, so no credential can reach facts.json.
{
  config,
  lib,
  ...
}: {
  options.infra.facts = lib.mkOption {
    type = lib.types.attrsOf lib.types.anything;
    default = {};
    description = "The stack's facts (tofu references allowed). Empty: no `facts` output.";
  };

  # A stack whose modules found nothing to report (a server stack that
  # attaches another stack's addresses) has no output and no facts.json.
  config.output = lib.mkIf (lib.any (v: v != {}) (lib.attrValues config.infra.facts)) {
    facts = {
      value = config.infra.facts;
      sensitive = false;
      description = "Facts for the repo (infra/<stack>/facts.json, written by `facts <stack>`).";
    };
  };
}
