# shellcheck shell=bash
# op-bootstrap <environment>: make the 1Password items the repo declares
# for that environment (flake: infra.secrets.<environment>), skipping
# those that exist. Run by the owner, never by an agent (agents never
# create items). Prints no secret: generated values go from the generator
# through jq into `op item create` on stdin, never into argv, a file or
# the terminal; typed secrets are read at a hidden prompt.
# The devenv script puts jq, age-keygen and op on PATH.
set -euo pipefail

env="${1:?usage: op-bootstrap <environment>}"
cd "$DEVENV_ROOT"
system="$(nix eval --raw --impure --expr builtins.currentSystem)"
spec="$(nix eval --json ".#legacyPackages.$system.infraSecrets" | jq --arg env "$env" '.[$env] // empty')"
if [ -z "$spec" ]; then
  echo "op-bootstrap: no infra.secrets.$env in the flake" >&2
  exit 1
fi
account="$(jq -r .account <<<"$spec")"
vault="$(jq -r .vault <<<"$spec")"
echo "op-bootstrap $env: 1Password account $account, vault $vault"

exists() {
  op item get "$1" --account "$account" --vault "$vault" >/dev/null 2>&1
}

# Create an item from a JSON template on stdin.
create() {
  op item create --account "$account" --vault "$vault" >/dev/null
}

# A Password item from the value on stdin.
password_item() {
  jq -Rs --arg title "$1" '{title: $title, category: "PASSWORD",
    fields: [{id: "password", type: "CONCEALED", purpose: "PASSWORD",
              label: "password", value: (. | rtrimstr("\n"))}]}' | create
}

# An API Credential item, `credential` from stdin.
credential_item() {
  jq -Rs --arg title "$1" '{title: $title, category: "API_CREDENTIAL",
    fields: [{id: "credential", type: "CONCEALED", label: "credential", value: .}]}' | create
}

# 32 characters with upper case, lower case, a digit and one of `-_.+`.
password() {
  local pw="" pool
  while ! { [[ $pw =~ [a-z] ]] && [[ $pw =~ [A-Z] ]] && [[ $pw =~ [0-9] ]] && [[ $pw =~ [-_.+] ]]; }; do
    # Filter first, cut in bash: a `head` after `tr` would close the
    # pipe early and fail the pipeline under pipefail.
    pool="$(head -c 1024 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9_.+-')"
    pw="${pool:0:32}"
  done
  printf '%s' "$pw"
}

for title in $(jq -r '.items | keys[]' <<<"$spec"); do
  kind="$(jq -r --arg t "$title" '.items[$t].kind' <<<"$spec")"
  description="$(jq -r --arg t "$title" '.items[$t].description' <<<"$spec")"
  printf '\n== %s (%s)\n' "$title" "$kind"
  if [ -n "$description" ]; then echo "$description"; fi
  if exists "$title"; then
    echo "exists, left alone"
    continue
  fi
  case "$kind" in
    passphrase)
      head -c 48 /dev/urandom | base64 -w0 | password_item "$title"
      ;;
    password)
      password | password_item "$title"
      ;;
    age-key)
      key="$(age-keygen 2>/dev/null)"
      secret="$(grep '^AGE-SECRET-KEY-' <<<"$key")"
      public="$(age-keygen -y <<<"$secret")"
      unset key
      printf '%s' "$secret" | jq -Rs --arg title "$title" --arg public "$public" '{title: $title, category: "API_CREDENTIAL",
        fields: [{id: "credential", type: "CONCEALED", label: "credential", value: .},
                 {id: "public", type: "STRING", label: "public key", value: $public}]}' | create
      unset secret
      echo "public key (not secret): $public"
      ;;
    prompt)
      read -rp "value: " value
      [ -n "$value" ] || {
        echo "empty: stopped" >&2
        exit 1
      }
      printf '%s' "$value" | credential_item "$title"
      unset value
      ;;
    secret-prompt)
      read -rsp "value (hidden): " value
      echo
      [ -n "$value" ] || {
        echo "empty: stopped" >&2
        exit 1
      }
      printf '%s' "$value" | credential_item "$title"
      unset value
      ;;
    key-pair-prompt)
      read -rp "id (username): " id
      read -rsp "secret (hidden): " secret
      echo
      [ -n "$id" ] && [ -n "$secret" ] || {
        echo "empty: stopped" >&2
        exit 1
      }
      printf '%s' "$secret" | jq -Rs --arg title "$title" --arg id "$id" '{title: $title, category: "API_CREDENTIAL",
        fields: [{id: "username", type: "STRING", label: "username", value: $id},
                 {id: "credential", type: "CONCEALED", label: "credential", value: .}]}' | create
      unset id secret
      ;;
  esac
  echo "created"
done

printf '\n== done\nCheck every reference, redacted: env-check <stack>\n'
