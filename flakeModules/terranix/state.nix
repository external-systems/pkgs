# The state module every stack gets: the backend from the repo's
# `infra.state` and, unless switched off, OpenTofu state and plan
# encryption.
#
# s3: one versioned bucket for the whole org, key
# <prefix>/<stack>/terraform.tfstate (one prefix per repo; the repo's
# IAM user may touch only its prefix), OpenTofu's S3 lock file. A stack
# with an environment keeps its state under <prefix>/<environment>/, so
# each environment can have an IAM user limited to its own states.
# Workspaces go under <prefix>/env: as well, so a prefix-limited user
# can list them. Bucket versioning is the history: roll back by copying
# an old version over the current object. `state-check` proves
# versioning and the lock with the repo's own key.
#
# Credentials: AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY from the
# .env.schema belong to the state backend. A stack that uses the AWS
# provider gives it a key of its own (stack.nix refuses otherwise), or
# the provider would run with the state key.
#
# endpoint: an S3-compatible service instead of AWS. It turns on path
# style and skips the AWS-only calls and checksums.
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
  environment ? null,
}: {lib, ...}: let
  scope =
    if environment == null
    then state.prefix
    else "${state.prefix}/${environment}";
in {
  terraform = lib.mkMerge [
    # use_lockfile and state encryption.
    {required_version = ">= 1.10";}

    (lib.mkIf (state.backend == "s3") {
      backend.s3 = lib.mkMerge [
        {
          inherit (state) bucket region;
          key = "${scope}/${name}/terraform.tfstate";
          workspace_key_prefix = "${scope}/env:";
          use_lockfile = true;
        }
        (lib.mkIf (state.endpoint != null) {
          endpoints.s3 = state.endpoint;
          use_path_style = true;
          skip_credentials_validation = true;
          skip_requesting_account_id = true;
          skip_metadata_api_check = true;
          skip_region_validation = true;
          # Most S3-compatible services lack the newer AWS checksums
          # (opentofu/opentofu#2605).
          skip_s3_checksum = true;
        })
      ];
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
