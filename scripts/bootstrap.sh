#!/usr/bin/env bash
# One-time setup of a new AWS account for this repo (own account, Wiz CloudLabs, ...).
# Run locally with admin credentials for the TARGET account, then push/trigger the pipelines.
#
#   aws sts get-caller-identity          # make sure these are the right keys
#   scripts/bootstrap.sh                 # state bucket + OIDC provider + pipeline roles, then GitHub vars
#
# - The bootstrap state is local and kept PER ACCOUNT (Terraform workspace acct-<id>), so
#   switching keys never makes Terraform try to manage another account's resources.
# - Reuses an existing GitHub OIDC provider instead of failing on "already exists".
# - Then runs configure-github.sh --variables: repository variables (state bucket, role ARNs,
#   cluster admin = the caller) are overwritten with this account's values.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
B="$ROOT/infrastructure/terraform/bootstrap"
REGION="${AWS_REGION:-us-east-1}"

ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
CALLER=$(aws sts get-caller-identity --query Arn --output text)
echo "==> target account ****${ACCOUNT: -4} as ${CALLER##*/}, region $REGION"
read -r -p "Bootstrap THIS account? [y/N] " ok
[ "$ok" = "y" ] || { echo "aborted"; exit 1; }

terraform -chdir="$B" init -input=false >/dev/null

# Per-account local state. An existing default-workspace state (first account) keeps working.
ws="acct-$ACCOUNT"
terraform -chdir="$B" workspace select default >/dev/null
default_bucket=$(terraform -chdir="$B" output -raw state_bucket 2>/dev/null || true)
if [ -n "$default_bucket" ] && [[ "$default_bucket" == *"-$ACCOUNT-"* ]]; then
  ws=default
fi
terraform -chdir="$B" workspace select -or-create "$ws" >/dev/null
echo "==> bootstrap state: workspace '$ws'"

oidc_flag=true
if aws iam get-open-id-connect-provider \
  --open-id-connect-provider-arn "arn:aws:iam::$ACCOUNT:oidc-provider/token.actions.githubusercontent.com" >/dev/null 2>&1 \
  && ! terraform -chdir="$B" state list 2>/dev/null | grep -q 'aws_iam_openid_connect_provider.github'; then
  echo "==> GitHub OIDC provider already exists in the account: reusing it"
  oidc_flag=false
fi

terraform -chdir="$B" apply -var "region=$REGION" -var "create_github_oidc_provider=$oidc_flag"

"$ROOT/scripts/configure-github.sh" --variables
echo "==> next: Actions -> infra -> Run workflow (apply), approve the infra-production deployment"
