# The cert-manager profile, rendered into
# manifests/cert-manager/<version>.yaml; keys checked against chart
# v1.22.0. Upstream's defaults, and:
# - the CRDs are part of the manifest;
# - the Gateway API is on (its CRDs have to be in the cluster first);
# - no start-up check: it is a Helm hook, and nobody runs Helm here.
{images, ...}: let
  pin = name: {
    repository = images.${name}.repo;
    inherit (images.${name}) tag digest;
  };
in {
  crds.enabled = true;
  config = {
    apiVersion = "controller.config.cert-manager.io/v1alpha1";
    kind = "ControllerConfiguration";
    gatewayAPI.enabled = true;
  };
  image = pin "controller";
  webhook.image = pin "webhook";
  cainjector.image = pin "cainjector";
  acmesolver.image = pin "acmesolver";
  startupapicheck.enabled = false;
}
