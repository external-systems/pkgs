# shellcheck shell=bash
# Prove that a repo's state place works, with the repo's own key
# (infra.state.backend = "s3"): versioning is on, the repo's prefix can
# be listed, and OpenTofu's S3 lock file locks. Run through the devenv
# script `state-check`, which loads the state key from 1Password.
# BUCKET, REGION, PREFIX and ENDPOINT (empty: AWS) come from the repo's
# `infra.state` (flakeModules.terranix). An argument is an environment:
# the check then runs under <prefix>/<environment>, where that
# environment's key is allowed.
#
# It creates nothing lasting: one empty probe object under the prefix,
# deleted again (on a versioned bucket a delete marker stays until the
# bucket's lifecycle expires it). Run it once per new repo and after any
# change to the repo's IAM policy.

if [ -n "${1:-}" ]; then
  PREFIX="$PREFIX/$1"
fi
echo "checking s3://$BUCKET/$PREFIX/"
export AWS_DEFAULT_REGION="$REGION"
s3() {
  if [ -n "$ENDPOINT" ]; then
    aws --endpoint-url "$ENDPOINT" "$@"
  else
    aws "$@"
  fi
}
fail=0

# Versioning is the state's history (rollback = copy an old version
# back). AWS buckets must have it; other services may not support it.
versioning="$(s3 s3api get-bucket-versioning --bucket "$BUCKET" --query Status --output text)"
if [ "$versioning" = Enabled ]; then
  echo "versioning: Enabled"
elif [ -n "$ENDPOINT" ]; then
  echo "versioning: '$versioning' (custom endpoint: not required, but there is no state history)"
else
  echo "error: bucket $BUCKET has versioning '$versioning'; the org state bucket must have it Enabled (the bucket owner turns it on)" >&2
  fail=1
fi

# tofu lists the prefix for workspaces; rollback lists versions.
s3 s3api list-objects-v2 --bucket "$BUCKET" --prefix "$PREFIX/" --max-items 1 >/dev/null
echo "list $PREFIX/: ok"
if [ "$versioning" = Enabled ]; then
  s3 s3api list-object-versions --bucket "$BUCKET" --prefix "$PREFIX/" --max-items 1 >/dev/null
  echo "list versions $PREFIX/: ok"
fi

# The lock proof: a second create-only write of the same key must fail.
probe="$PREFIX/.state-check-$(date +%s)"
empty="$(mktemp)"
trap 'rm -f "$empty"; s3 s3api delete-object --bucket "$BUCKET" --key "$probe" >/dev/null 2>&1 || true' EXIT
s3 s3api put-object --bucket "$BUCKET" --key "$probe" --body "$empty" --if-none-match '*' >/dev/null
if s3 s3api put-object --bucket "$BUCKET" --key "$probe" --body "$empty" --if-none-match '*' >/dev/null 2>&1; then
  echo "error: the second create-only write succeeded: conditional writes do not work here, so OpenTofu's lock file would not lock" >&2
  fail=1
else
  echo "lock proof: ok (second create-only write refused)"
fi
s3 s3api delete-object --bucket "$BUCKET" --key "$probe" >/dev/null
echo "probe deleted: ok"

if [ "$fail" = 0 ]; then
  echo "state-check: ok (s3://$BUCKET/$PREFIX/)"
else
  echo "state-check: failed" >&2
  exit 1
fi
