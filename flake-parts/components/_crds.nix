# A CRD component: upstream's own CRD files, pinned, joined into one
# committed manifest. Nothing is changed but the layout (block style). The
# build fails unless the CRDs in it are exactly `crds`, the list a
# consumer waits for (lib.<name>.crds). Not a module itself (import-tree
# skips `_` files).
{
  name,
  crds,
}:
import ./_chart-component.nix {
  inherit name;
  # Cluster-scoped objects only; the argument is the kind's shape.
  namespace = "kube-system";
  renderManifest = {
    pkgs,
    release,
    ...
  }:
    pkgs.runCommand "manifest-${name}" {
      nativeBuildInputs = [pkgs.yq-go];
      wanted = builtins.concatStringsSep "\n" (builtins.sort builtins.lessThan crds);
    } ''
      for file in ${toString (map pkgs.fetchurl release.files)}; do
        printf -- '---\n'
        cat "$file"
      done > upstream.yaml
      yq eval --prettyPrint '.' upstream.yaml > $out
      sed -i 's/[[:space:]]*$//' $out
      yq eval -N 'select(.kind == "CustomResourceDefinition") | .metadata.name' $out | LC_ALL=C sort > found
      diff -u <(printf '%s\n' "$wanted") found
      [ "$(yq eval -N '.kind' upstream.yaml | grep -c .)" = "$(yq eval -N '.kind' $out | grep -c .)" ]
    '';
  extraLib = {inherit crds;};
}
