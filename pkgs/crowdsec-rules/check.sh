# shellcheck shell=bash
# Run by checks.crowdsec-rules.
: "${rules:?}" "${patterns:?}" "${out:?}"
mkdir -p state etc/{hub,notifications,plugins}
cp -r --no-preserve=mode "$rules"/config/. etc/
# The engine writes into its data directory too.
ln -s "$rules"/data/* state/
echo '{}' > etc/hub/.index.json
echo 'simulation: false' > etc/simulation.yaml
cat > etc/profiles.yaml <<'YAML'
name: ban
filters: ["Alert.Remediation == true && Alert.GetScope() == 'Ip'"]
decisions: [{type: ban, duration: 4h}]
on_success: break
YAML
printf '{}' > etc/console.yaml
cat > config.yaml <<YAML
common: {log_media: stdout, log_level: info}
config_paths:
  config_dir: $PWD/etc
  data_dir: $PWD/state
  hub_dir: $PWD/etc/hub
  index_path: $PWD/etc/hub/.index.json
  simulation_path: $PWD/etc/simulation.yaml
  notification_dir: $PWD/etc/notifications
  plugin_dir: $PWD/etc/plugins
  pattern_dir: $patterns
crowdsec_service: {parser_routines: 1, buckets_routines: 1, output_routines: 1}
db_config: {type: sqlite, db_path: $PWD/state/crowdsec.db, use_wal: false}
api:
  client: {credentials_path: $PWD/state/credentials.yaml}
  server: {listen_uri: "127.0.0.1:18081", profiles_path: $PWD/etc/profiles.yaml, console_path: $PWD/etc/console.yaml}
prometheus: {enabled: false}
YAML
cscli -c config.yaml machines add check --auto --file state/credentials.yaml

# One client asks for files nobody should serve; another reads pages.
now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
line() {
  printf '{"ClientHost":"%s","ClientAddr":"%s:4000","RequestMethod":"GET","RequestPath":"%s","RequestProtocol":"HTTP/2.0","RequestHost":"app.example.com","DownstreamStatus":%s,"DownstreamContentSize":19,"Duration":100000,"RouterName":"app@file","request_User-Agent":"Mozilla/5.0","time":"%s"}\n' "$1" "$1" "$2" "$3" "$now"
}
for path in .env .git/config .aws/credentials .ssh/id_rsa backup.sql .htpasswd .git/HEAD .env.local config.php.bak dump.sql .svn/entries .DS_Store; do
  line 192.0.2.66 "/$path" 404
done > access.log
for page in / /about /contact; do line 198.51.100.7 "$page" 200; done >> access.log

# After a replay the engine exits with 1 or hangs, also when all went
# well: its log is the result.
timeout --kill-after=5 90 crowdsec -c config.yaml -dsn "file://$PWD/access.log" -type traefik > engine.log 2>&1 &
engine=$!
for _ in $(seq 80); do
  if grep -q 'Acquisition is finished' engine.log || ! kill -0 "$engine" 2> /dev/null; then break; fi
  sleep 1
done
# the last alerts leave after the last line
sleep 3
kill "$engine" 2> /dev/null || true
wait "$engine" || true
# The engine always looks for a location database; no rule here reads it.
if grep -vF GeoLite2-City.mmdb engine.log | grep -E 'level=(error|fatal)|unable to init|Ignoring file' >&2; then
  echo "the engine did not take every rule" >&2
  exit 1
fi
{ grep -oE 'Ip [0-9.]+ performed [^ ]+' engine.log || true; } | sort -u | tee found
grep -q '192.0.2.66' found || {
  cat engine.log >&2
  exit 1
}
if grep -q '198.51.100.7' found; then
  echo "a reader was taken for a scanner" >&2
  exit 1
fi
touch "$out"
