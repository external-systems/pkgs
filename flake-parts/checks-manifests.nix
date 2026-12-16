# The committed Cilium manifests are valid for the API server: every
# value under a ConfigMap's `data` is a string. The chart writes
# `extraConfig` as given, so a Nix boolean there renders `key: true`,
# which `kubectl apply` refuses ("cannot unmarshal bool into ...
# ConfigMap.data of type string"). A consumer that re-renders the
# values would hide it; one that applies the file would not.
_: {
  perSystem = {pkgs, ...}: {
    checks.manifests-configmap-strings =
      pkgs.runCommand "manifests-configmap-strings" {
        nativeBuildInputs = [pkgs.yq-go];
      } ''
        bad=0
        for file in ${../manifests/cilium}/*.yaml; do
          found="$(yq eval -N '
            select(.kind == "ConfigMap") | .metadata.name as $name
            | (.data // {}) | to_entries | .[]
            | select(.value | tag != "!!str")
            | $name + ": " + .key + " is " + (.value | tag)' "$file")"
          if [ -n "$found" ]; then
            echo "$(basename "$file"):" >&2
            echo "$found" >&2
            bad=1
          fi
        done
        [ "$bad" = 0 ]
        touch "$out"
      '';
  };
}
