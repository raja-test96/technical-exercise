#!/usr/bin/env bash
# One-time setup of a new AWS account for this repo (own account, Wiz CloudLabs, ...).
# Run locally with admin credentials for the TARGET account, then push/trigger the pipelines.
#
#   aws sts get-caller-identity          # make sure these are the right keys
#   scripts/bootstrap.sh                 # state bucket + OIDC provider + pipeline roles, then GitHub vars
#   APP_DOMAIN=todo.college scripts/bootstrap.sh   # + Route 53 zone for optional TLS (prints the
#                                        #   name servers to set at GoDaddy, once per account)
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

# Keep the domain of a previous run unless APP_DOMAIN is given (dropping it would delete the zone
# and force a new GoDaddy delegation). APP_DOMAIN=none removes it on purpose.
APP_DOMAIN="${APP_DOMAIN:-$(terraform -chdir="$B" output -raw app_domain 2>/dev/null || true)}"
[ "$APP_DOMAIN" = "none" ] && APP_DOMAIN=""

terraform -chdir="$B" apply -var "region=$REGION" -var "create_github_oidc_provider=$oidc_flag" \
  -var "app_domain=$APP_DOMAIN"

"$ROOT/scripts/configure-github.sh" --variables
if [ -n "$APP_DOMAIN" ]; then
  echo "==> TLS: delegate $APP_DOMAIN to this account at GoDaddy (once per account):"
  terraform -chdir="$B" output -json app_zone_name_servers | tr -d '[]" ' | tr ',' '\n' | sed 's/^/     /'
  if [[ "$APP_DOMAIN" == *.*.* ]]; then
    echo "   GoDaddy -> ${APP_DOMAIN#*.} -> DNS -> Add 4 NS records, name '${APP_DOMAIN%%.*}', one per server above"
  else
    echo "   GoDaddy -> $APP_DOMAIN -> DNS -> Nameservers -> Change -> \"I'll use my own nameservers\" -> the 4 above"
  fi
  echo "   Check: dig +short NS $APP_DOMAIN @1.1.1.1   (the pipeline turns TLS on once this matches)"
fi
echo "==> next: Actions -> infra -> Run workflow (apply), approve the infra-production deployment"
