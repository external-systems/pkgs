# shellcheck shell=bash
# A stand-in Local API with two bans, Traefik with the plugin, and clients
# named in X-Forwarded-For. From the derivation: $plugin, $moduleName, $out.
: "${plugin:?}" "${moduleName:?}" "${out:?}"
cat > api.py <<'PY'
import json
from http.server import BaseHTTPRequestHandler, HTTPServer


class Decisions(BaseHTTPRequestHandler):
    def do_GET(self):
        bans = [{"id": n, "origin": "test", "type": "ban", "scope": "Ip", "value": value, "duration": "4h", "scenario": "test"} for n, value in enumerate(["198.51.100.7", "2001:db8:1:2::"])]
        body = json.dumps({"new": bans, "deleted": []}).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


HTTPServer(("127.0.0.1", 18081), Decisions).serve_forever()
PY
cat > dynamic.yaml <<'YAML'
http:
  routers:
    all: {rule: "PathPrefix(`/`)", middlewares: [bouncer], service: ping@internal}
  middlewares:
    bouncer:
      plugin:
        bouncer:
          enabled: true
          crowdsecMode: stream
          crowdsecLapiHost: 127.0.0.1:18081
          crowdsecLapiKey: not-a-key
          updateIntervalSeconds: 1
          forwardedHeadersTrustedIps: [127.0.0.1/32]
YAML
cat > static.yaml <<YAML
entryPoints: {web: {address: "127.0.0.1:18080", forwardedHeaders: {trustedIPs: [127.0.0.1/32]}}}
ping: {manualRouting: true}
providers: {file: {filename: $PWD/dynamic.yaml}}
experimental: {localPlugins: {bouncer: {moduleName: $moduleName}}}
global: {checkNewVersion: false, sendAnonymousUsage: false}
YAML
config=$PWD/static.yaml log=$PWD/log
python3 api.py > api.log 2>&1 &
(cd "$plugin" && exec traefik --configFile="$config") > "$log" 2>&1 &

answer() { curl --silent --max-time 2 --output /dev/null --write-out '%{http_code}' --header "X-Forwarded-For: $1" http://127.0.0.1:18080/ || true; }
for _ in $(seq 30); do
  if [ "$(answer 198.51.100.7)" = 403 ]; then break; fi
  sleep 1
done
bad=0
while read -r client want what; do
  got="$(answer "$client")"
  if [ "$got" != "$want" ]; then
    echo "$what ($client): $got, not $want" >&2
    bad=1
  fi
done <<'CASES'
198.51.100.7 403 a banned IPv4 client
198.51.100.8 200 its neighbour
2001:db8:1:2:: 403 the first address of a banned /64
2001:db8:1:2:3:4:5:6 403 another address of that /64
2001:db8:1:3::6 200 an address of the next /64
CASES
if [ "$bad" != 0 ]; then
  cat "$log" >&2
  exit 1
fi
kill %1 %2
touch "$out"
