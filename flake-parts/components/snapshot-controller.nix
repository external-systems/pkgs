# Snapshot controller component: the VolumeSnapshot CRDs (group
# snapshots included) and the snapshot controller of
# kubernetes-csi/external-snapshotter as one committed manifest, plus the
# controller's airgap image. Upstream ships plain files, no chart: the
# render joins the pinned files in their kustomization order, writes them
# in block style and sets the controller's image to the pinned
# `tag@digest`. Nothing else is changed (upstream: two replicas with
# leader election, namespace kube-system).
import ./_chart-component.nix {
  name = "snapshot-controller";
  namespace = "kube-system";
  renderManifest = {
    pkgs,
    release,
    images,
  }:
    pkgs.runCommand "manifest-snapshot-controller" {
      nativeBuildInputs = [pkgs.yq-go];
      image = "${images.controller.repo}:${images.controller.pinnedTag}";
    } ''
      for file in ${toString (map pkgs.fetchurl release.files)}; do
        printf -- '---\n'
        cat "$file"
      done > upstream.yaml
      yq eval --prettyPrint '
        (select(.kind == "Deployment") | .spec.template.spec.containers[] | select(.name == "snapshot-controller") | .image) = strenv(image)
      ' upstream.yaml > $out
      sed -i 's/[[:space:]]*$//' $out
      # one Deployment, with the pinned image; every upstream object kept
      [ "$(grep -c "image: $image" $out)" = 1 ]
      [ "$(yq eval -N '.kind' upstream.yaml | grep -c .)" = "$(yq eval -N '.kind' $out | grep -c .)" ]
    '';
  extraLib = {
    # What a consumer waits for before it applies a VolumeSnapshotClass.
    crds = [
      "volumesnapshotclasses.snapshot.storage.k8s.io"
      "volumesnapshotcontents.snapshot.storage.k8s.io"
      "volumesnapshots.snapshot.storage.k8s.io"
    ];
  };
}
