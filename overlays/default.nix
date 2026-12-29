final: prev:
(prev.lib.composeManyExtensions [
  (import ./kubernetes.nix)
  (import ./ifstate.nix)
  (import ./ingress.nix)
  (import ./tailnet.nix)
  (import ./tools.nix)
  (import ./odoo.nix)
])
final
prev
