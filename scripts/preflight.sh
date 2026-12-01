#!/usr/bin/env bash
# Read-only checks that make the same code deploy cleanly into any AWS account (own account,
# Wiz CloudLabs, ...). Run after `terraform init` (it reads the state to tell "ours" from
# "already in the account"). Uses only Describe/List/Get calls.
#
#   - Config recorder / GuardDuty detector / Security Hub that already exist OUTSIDE our state
#     -> switch the matching Terraform flag off (only one of each is allowed per account/region),
#        instead of failing mid-apply with "already exists".
#   - Account-level S3 Block Public Access that would reject the (intentionally) public backup
#     bucket policy [W5] -> fail now with the fix, instead of failing 15 minutes into the apply.
#   - Optional app domain (TF_VAR_app_domain): turn TLS on only if public DNS already delegates
#     the domain to this account's Route 53 zone; otherwise stay HTTP-only and say what to set.
#
# In GitHub Actions the flags go to $GITHUB_ENV (picked up by later steps as TF_VAR_*);
# locally they are printed as `export` lines:  eval "$(scripts/preflight.sh)"
set -euo pipefail

TF_DIR="${TF_DIR:-infrastructure/terraform/environments/dev}"
REGION="${AWS_REGION:-us-east-1}"

log() { echo "preflight: $*" >&2; }
set_var() {
  if [ -n "${GITHUB_ENV:-}" ]; then echo "$1=$2" >> "$GITHUB_ENV"; else echo "export $1=$2"; fi
  log "  -> $1=$2"
}

ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
log "account ****${ACCOUNT: -4}, region $REGION"

STATE=$(terraform -chdir="$TF_DIR" state list 2>/dev/null || true)
in_state() { grep -qxF "$1" <<<"$STATE"; }

# --- AWS Config recorder (max 1 per region)
recorders=$(aws configservice describe-configuration-recorders --region "$REGION" \
  --query 'ConfigurationRecorders[].name' --output text 2>/dev/null || true)
if [ -n "$recorders" ] && [ "$recorders" != "None" ] \
  && ! in_state 'module.security.aws_config_configuration_recorder.this[0]'; then
  log "Config recorder already exists ($recorders): reusing it, adding only our rules"
  set_var TF_VAR_manage_config_recorder false
fi

# --- GuardDuty detector (max 1 per region)
detectors=$(aws guardduty list-detectors --region "$REGION" --query 'DetectorIds' --output text 2>/dev/null || true)
if [ -n "$detectors" ] && [ "$detectors" != "None" ] \
  && ! in_state 'module.security.aws_guardduty_detector.this[0]'; then
  log "GuardDuty already enabled outside Terraform: not creating a detector (check EKS audit log monitoring is on)"
  set_var TF_VAR_enable_guardduty false
fi

# --- Security Hub (enabled once per account/region)
if aws securityhub describe-hub --region "$REGION" >/dev/null 2>&1 \
  && ! in_state 'module.security.aws_securityhub_account.this[0]'; then
  log "Security Hub already enabled outside Terraform: not managing it (enable the FSBP standard if it is off)"
  set_var TF_VAR_enable_securityhub false
fi

# --- Account-level S3 Block Public Access vs. the public backup bucket [W5]
bpa=$(aws s3control get-public-access-block --account-id "$ACCOUNT" --region "$REGION" \
  --query '[PublicAccessBlockConfiguration.BlockPublicPolicy, PublicAccessBlockConfiguration.RestrictPublicBuckets]' \
  --output text 2>/dev/null || echo "False False")
if grep -q True <<<"$bpa"; then
  log "ERROR: account-level S3 Block Public Access is on (BlockPublicPolicy/RestrictPublicBuckets: $bpa)."
  log "The exercise requires a publicly readable backup bucket [W5], so the bucket policy would be rejected."
  log "Fix (account-wide setting, decide deliberately):"
  log "  aws s3control put-public-access-block --account-id <id> --public-access-block-configuration \\"
  log "    BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=false,RestrictPublicBuckets=false"
  exit 1
fi

# --- Optional TLS: is the app domain delegated from the registrar to this account's zone?
# Only then can ACM validate a certificate. Otherwise deploy HTTP-only (no error).
DOMAIN="${TF_VAR_app_domain:-}"
if [ -n "$DOMAIN" ]; then
  norm() { tr 'A-Z' 'a-z' | sed 's/\.$//' | grep -v '^$' | sort -u; }
  zone_id=$(aws route53 list-hosted-zones-by-name --dns-name "$DOMAIN" --max-items 1 \
    --query "HostedZones[?Name=='${DOMAIN}.' && Config.PrivateZone==\`false\`].Id | [0]" --output text 2>/dev/null || true)
  if [ -z "$zone_id" ] || [ "$zone_id" = "None" ]; then
    log "TLS off: no Route 53 zone for $DOMAIN in this account (run scripts/bootstrap.sh with APP_DOMAIN=$DOMAIN)"
    set_var TF_VAR_enable_tls false
  else
    want=$(aws route53 get-hosted-zone --id "$zone_id" --query 'DelegationSet.NameServers' --output text | tr '\t' '\n' | norm)
    have=$( { dig +short NS "$DOMAIN" @1.1.1.1; dig +short NS "$DOMAIN" @8.8.8.8; } 2>/dev/null | norm)
    if [ -n "$have" ] && [ "$have" = "$want" ]; then
      log "TLS on: $DOMAIN is delegated to this account's Route 53 zone"
      set_var TF_VAR_enable_tls true
    else
      log "TLS off: public DNS for $DOMAIN does not (yet) point at this account's zone."
      log "  set at GoDaddy: $(tr '\n' ' ' <<<"$want")"
      log "  public DNS now: $(tr '\n' ' ' <<<"${have:-<nothing>}")"
      set_var TF_VAR_enable_tls false
    fi
  fi
fi

log "ok"
