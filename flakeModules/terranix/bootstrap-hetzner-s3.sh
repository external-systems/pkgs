# shellcheck shell=bash
# Make the OpenTofu state bucket (once) and prove that OpenTofu's S3
# lock file works on it (infra.state.backend = "hetzner-s3"). Run by the
# owner through the devenv script `bootstrap-state`, which loads the S3
# key from 1Password. BUCKET, ENDPOINT and REGION come from the repo's
# `infra.state` (flakeModules.terranix).
#
# Safe to run again: it creates nothing that exists and changes no
# bucket setting.

export AWS_DEFAULT_REGION="$REGION"
s3() { aws --endpoint-url "$ENDPOINT" "$@"; }

if s3 s3api head-bucket --bucket "$BUCKET" 2>/dev/null; then
  echo "bucket $BUCKET exists"
else
  echo "creating bucket $BUCKET at $ENDPOINT"
  s3 s3 mb "s3://$BUCKET"
fi

# Hetzner refuses conditional writes on versioned buckets, and
# use_lockfile needs them. Versioning cannot be turned off again once on.
versioning="$(s3 s3api get-bucket-versioning --bucket "$BUCKET" --query Status --output text 2>/dev/null || true)"
case "$versioning" in
  "" | None) echo "versioning: off (required for the lock file)" ;;
  *)
    echo "error: bucket $BUCKET has versioning '$versioning'; OpenTofu's lock file needs an unversioned bucket. Make a new bucket and set infra.state.bucket." >&2
    exit 1
    ;;
esac

# The lock proof: a second create-only write of the same key must fail.
probe=".lock-probe-$(date +%s)"
empty="$(mktemp)"
trap 'rm -f "$empty"; s3 s3api delete-object --bucket "$BUCKET" --key "$probe" >/dev/null 2>&1 || true' EXIT
s3 s3api put-object --bucket "$BUCKET" --key "$probe" --body "$empty" --if-none-match '*' >/dev/null
if s3 s3api put-object --bucket "$BUCKET" --key "$probe" --body "$empty" --if-none-match '*' >/dev/null 2>&1; then
  echo "error: the second create-only write succeeded: conditional writes do not work here, so OpenTofu's lock file would not lock." >&2
  exit 1
fi
echo "lock proof: ok (second create-only write refused)"
echo "done: run 'plan <stack>' next"
