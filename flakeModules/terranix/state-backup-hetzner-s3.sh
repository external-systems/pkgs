# shellcheck shell=bash
# Copy a stack's current state object to <stack>/history/<UTC time>.tfstate
# and keep the newest KEEP copies (infra.state.history). The bucket is
# unversioned (Hetzner refuses conditional writes on versioned buckets),
# so this is the state's only history. A server-side copy: the state
# stays encrypted and never touches the disk. Run by `tofu-<stack>
# --backup-state` right before an apply, inside its `varlock run`.
#
# BUCKET, ENDPOINT, REGION, STACK and KEEP come from the flake.

export AWS_DEFAULT_REGION="$REGION"
s3() { aws --endpoint-url "$ENDPOINT" "$@"; }

key="$STACK/terraform.tfstate"
if ! s3 s3api head-object --bucket "$BUCKET" --key "$key" >/dev/null 2>&1; then
  echo "state backup: no state yet for $STACK, nothing to keep"
  exit 0
fi

copy="$STACK/history/$(date -u +%Y%m%dT%H%M%SZ).tfstate"
s3 s3api copy-object --bucket "$BUCKET" --copy-source "$BUCKET/$key" --key "$copy" >/dev/null
echo "state backup: $copy"

# Newest first; drop everything after the first KEEP.
s3 s3api list-objects-v2 --bucket "$BUCKET" --prefix "$STACK/history/" \
  --query 'Contents[].Key' --output text |
  tr '\t' '\n' | grep -v '^None$' | sort -r | tail -n +"$((KEEP + 1))" |
  while read -r old; do
    [ -n "$old" ] || continue
    s3 s3api delete-object --bucket "$BUCKET" --key "$old" >/dev/null
    echo "state backup: pruned $old"
  done
