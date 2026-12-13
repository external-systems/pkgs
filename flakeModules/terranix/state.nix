# The state module every stack gets: the backend from the repo's
# `infra.state` and, unless switched off, OpenTofu state and plan
# encryption.
#
# hetzner-s3: Hetzner Object Storage, one bucket per repo, key
# <stack>/terraform.tfstate, OpenTofu's S3 lock file. Hetzner refuses
# conditional writes on versioned buckets, so the bucket stays
# unversioned (`bootstrap-state` makes it so and proves the lock).
# Credentials: AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY from the
# .env.schema.
#
# null: local state in .tofu/<stack> (gitignored): fixtures and
# throwaway experiments only.
#
# Encryption: pbkdf2 passphrase from TF_VAR_state_passphrase,
# aes_gcm, enforced (tofu refuses to write state or a plan unencrypted).
# Losing the passphrase loses the state.
{
  state,
  name,
}: {lib, ...}: {
  terraform = lib.mkMerge [
    # use_lockfile and state encryption.
    {required_version = ">= 1.10";}

    (lib.mkIf (state.backend == "hetzner-s3") {
      backend.s3 = {
        inherit (state) bucket;
        key = "${name}/terraform.tfstate";
        # Hetzner has no regions; any string passes with validation off.
        region = state.location;
        endpoints.s3 = "https://${state.location}.your-objectstorage.com";
        use_path_style = true;
        use_lockfile = true;
        skip_credentials_validation = true;
        skip_requesting_account_id = true;
        skip_metadata_api_check = true;
        skip_region_validation = true;
        # Hetzner does not implement the newer AWS checksums
        # (opentofu/opentofu#2605).
        skip_s3_checksum = true;
      };
    })

    # https://opentofu.org/docs/language/state/encryption/
    # keys and method take a bare static reference: in JSON a "${...}"
    # is a template, which tofu rejects here.
    (lib.mkIf state.encryption {
      encryption = {
        key_provider.pbkdf2.passphrase.passphrase = "\${var.state_passphrase}";
        method.aes_gcm.default.keys = "key_provider.pbkdf2.passphrase";
        state = {
          method = "method.aes_gcm.default";
          enforced = true;
        };
        plan = {
          method = "method.aes_gcm.default";
          enforced = true;
        };
      };
    })
  ];

  variable = lib.mkIf state.encryption {
    state_passphrase = {
      type = "string";
      sensitive = true;
      description = "State and plan encryption passphrase (TF_VAR_state_passphrase, from 1Password; at least 16 characters).";
    };
  };
}
