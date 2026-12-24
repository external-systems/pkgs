# external-snapshotter v8.6.0: upstream's own files (it has no chart) and
# the controller image. The files are those its two kustomizations list
# (client/config/crd, deploy/kubernetes/snapshot-controller). The tag's
# Deployment still names image v8.5.0; the render sets the release's own
# image, pinned by digest. `sha256` pins the dockerTools.pullImage
# output; refresh via the fake-hash build when adding a release.
let
  base = "https://raw.githubusercontent.com/kubernetes-csi/external-snapshotter/v8.6.0";
in {
  files = [
    {
      url = "${base}/client/config/crd/snapshot.storage.k8s.io_volumesnapshotclasses.yaml";
      hash = "sha256-deZWWqwsDylJ7RPqiEu6o4jLe+V2tVi3Cc8RaOARgo0=";
    }
    {
      url = "${base}/client/config/crd/snapshot.storage.k8s.io_volumesnapshotcontents.yaml";
      hash = "sha256-iVo8HnO2Dwag3rVm3RI9Ab3xsu/F1f9SMf+LvPQtr8c=";
    }
    {
      url = "${base}/client/config/crd/snapshot.storage.k8s.io_volumesnapshots.yaml";
      hash = "sha256-sDIRbph/sdfZPOx9lCgzreudlcm9x+AMELKAwv5KbDM=";
    }
    {
      url = "${base}/client/config/crd/groupsnapshot.storage.k8s.io_volumegroupsnapshotclasses.yaml";
      hash = "sha256-CsGyTGKOc/vjNSwhx5KXB0UyUqZAchhHJ6gtLzxC/FE=";
    }
    {
      url = "${base}/client/config/crd/groupsnapshot.storage.k8s.io_volumegroupsnapshotcontents.yaml";
      hash = "sha256-3BSLl5jkqggKs+LcBoHgKe91yjGt/fls8KFOwwnqnHk=";
    }
    {
      url = "${base}/client/config/crd/groupsnapshot.storage.k8s.io_volumegroupsnapshots.yaml";
      hash = "sha256-Wausy+noWmEYSEidpT2FXbSrYGiUsMTKsQmldLSpWxA=";
    }
    {
      url = "${base}/deploy/kubernetes/snapshot-controller/rbac-snapshot-controller.yaml";
      hash = "sha256-mcSsSAtslWO+DYVZninMe2iyWoLSULDniXJnJ1UejTg=";
    }
    {
      url = "${base}/deploy/kubernetes/snapshot-controller/setup-snapshot-controller.yaml";
      hash = "sha256-kgFm/5ABID6d7yUEkD6xls0dpV1SDwIoB8xqyC747ro=";
    }
  ];

  images = [
    {
      name = "controller";
      repo = "registry.k8s.io/sig-storage/snapshot-controller";
      tag = "v8.6.0";
      digest = "sha256:81e79f205083f105e573ba2ebfe5964ede7f69a154e8627f53ebbbccd3ed9f70";
      sha256 = {
        amd64 = "sha256-ZnsrGSS+fWa2hWzIbRpXAZ+IrAFyt//kc+gkmZHyFos=";
        arm64 = "sha256-0yH94m2ZPnmNfr/pmJLhv4F01NolAV5B3aaexyipx/g=";
      };
    }
  ];
}
