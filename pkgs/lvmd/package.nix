# topolvm/topolvm lvmd: the gRPC service TopoLVM's node plugin asks to
# create, resize and remove logical volumes, built alone for hosts that
# run it as a systemd service (chart value `lvmd.managed: false`). Only
# ./cmd/lvmd, as upstream's Makefile builds it (`build/lvmd`: static,
# CGO off); the controller, node plugin and sidecars stay in the image.
# The version is the TopoLVM chart's app version (pkgs/topolvm):
# checks.lvmd-version keeps them equal.
{
  lib,
  buildGoModule,
  fetchFromGitHub,
}:
buildGoModule (finalAttrs: {
  pname = "lvmd";
  version = "0.43.0";

  src = fetchFromGitHub {
    owner = "topolvm";
    repo = "topolvm";
    tag = "v${finalAttrs.version}";
    hash = "sha256-QwpbC9daLmNlpv44YOPuOpnvJOJKy/FX1UMSmI9SCIg=";
  };

  vendorHash = "sha256-tX5gy4sj5mP+L1MhQrARBohmSjyX6wD2iB4t33Zmj8E=";

  subPackages = ["cmd/lvmd"];

  env.CGO_ENABLED = "0";

  # The lvmd tests create loop devices and volume groups (root).
  doCheck = false;

  ldflags = [
    "-s"
    "-w"
    "-X github.com/topolvm/topolvm.Version=${finalAttrs.version}"
  ];

  # `lvmd --version` prints the version and needs no config file.
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    $out/bin/lvmd --version | grep -F "${finalAttrs.version}"
    $out/bin/lvmd --help > /dev/null
    runHook postInstallCheck
  '';

  meta = {
    description = "TopoLVM's lvmd, the gRPC service that manages LVM volumes on a node";
    longDescription = ''
      lvmd alone, for a host that runs it as a systemd service instead of
      a pod (TopoLVM chart: lvmd.managed false, node.lvmdEmbedded false).

      The essentials of upstream's unit (deploy/systemd/lvmd.service):
      Type=simple, Restart=on-failure, RestartForceExitStatus=SIGPIPE,
      Wants= and After=lvm2-monitor.service, the directory of the socket
      (/run/topolvm) made before the start, WantedBy=multi-user.target,
      and ExecStart=lvmd. It runs as root.

      Flags: --config (default /etc/topolvm/lvmd.yaml),
      --metrics-bind-address (default :8080, empty turns metrics off).
      The config names the socket (socket-name, default
      /run/topolvm/lvmd.sock: the path the node plugin mounts from the
      host) and the device classes. lvmd exits when a configured volume
      group or thin pool does not exist.

      lvmd runs lvm through lvm-command-prefix, whose default enters PID
      1's namespaces with /usr/bin/nsenter and runs /sbin/lvm: right
      inside a pod, wrong on a host. On the host set the prefix to the
      lvm binary alone, for example ["/run/current-system/sw/bin/lvm"]
      on NixOS.
    '';
    homepage = "https://github.com/topolvm/topolvm";
    changelog = "https://github.com/topolvm/topolvm/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.asl20;
    mainProgram = "lvmd";
    platforms = lib.platforms.linux;
  };
})
