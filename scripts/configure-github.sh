#!/usr/bin/env bash
# Applies the repository security controls (idempotent). Requires `gh` with admin on the repo.
#
#   scripts/configure-github.sh                 # repo settings, environments, branch protection
#   scripts/configure-github.sh --variables     # + Actions variables from the bootstrap outputs
set -euo pipefail

REPO="${REPO:-raja-test96/technical-exercise}"
ROOT=$(cd "$(dirname "$0")/.." && pwd)

echo "==> security & analysis: secret scanning + push protection, Dependabot alerts/updates"
gh api -X PATCH "repos/$REPO" --input - >/dev/null <<'JSON'
{
  "security_and_analysis": {
    "secret_scanning": {"status": "enabled"},
    "secret_scanning_push_protection": {"status": "enabled"}
  },
  "delete_branch_on_merge": true,
  "allow_auto_merge": false
}
JSON
gh api -X PUT "repos/$REPO/vulnerability-alerts" >/dev/null
gh api -X PUT "repos/$REPO/automated-security-fixes" >/dev/null

echo "==> Actions: default GITHUB_TOKEN read-only, Actions cannot approve PRs"
gh api -X PUT "repos/$REPO/actions/permissions/workflow" \
  -f default_workflow_permissions=read -F can_approve_pull_request_reviews=false >/dev/null

echo "==> environments"
OWNER_ID=$(gh api "users/$(gh api user --jq .login)" --jq .id)
# infra-production: a human must approve every apply/destroy; deployable from main only.
gh api -X PUT "repos/$REPO/environments/infra-production" --input - >/dev/null <<JSON
{
  "wait_timer": 0,
  "prevent_self_review": false,
  "reviewers": [{"type": "User", "id": $OWNER_ID}],
  "deployment_branch_policy": {"protected_branches": true, "custom_branch_policies": false}
}
JSON
# app-production: no manual gate (deploys on merge), but only from the protected main branch.
gh api -X PUT "repos/$REPO/environments/app-production" --input - >/dev/null <<'JSON'
{
  "deployment_branch_policy": {"protected_branches": true, "custom_branch_policies": false}
}
JSON

echo "==> branch protection on main"
gh api -X PUT "repos/$REPO/branches/main/protection" --input - >/dev/null <<'JSON'
{
  "required_status_checks": {
    "strict": true,
    "contexts": ["fmt / validate / IaC scan", "go vet / test / govulncheck", "docker build / image scan / manifest scan", "gitleaks", "codeql"]
  },
  "enforce_admins": false,
  "required_pull_request_reviews": {
    "required_approving_review_count": 1,
    "dismiss_stale_reviews": true,
    "require_last_push_approval": true
  },
  "restrictions": null,
  "required_linear_history": true,
  "allow_force_pushes": false,
  "allow_deletions": false,
  "required_conversation_resolution": true
}
JSON
# enforce_admins=false: this is a single-maintainer repo, so the owner can still merge
# (GitHub does not let you approve your own PR). Everyone else needs a review + green checks.

if [ "${1:-}" = "--variables" ]; then
  echo "==> Actions variables from bootstrap outputs (role ARNs are identifiers, not secrets)"
  B="$ROOT/infrastructure/terraform/bootstrap"
  gh variable set TF_STATE_BUCKET          -R "$REPO" -b "$(terraform -chdir="$B" output -raw state_bucket)"
  gh variable set AWS_INFRA_PLAN_ROLE_ARN  -R "$REPO" -b "$(terraform -chdir="$B" output -raw infra_plan_role_arn)"
  gh variable set AWS_INFRA_APPLY_ROLE_ARN -R "$REPO" -b "$(terraform -chdir="$B" output -raw infra_apply_role_arn)"
  gh variable set AWS_APP_DEPLOY_ROLE_ARN  -R "$REPO" -b "$(terraform -chdir="$B" output -raw app_deploy_role_arn)"
  # Cluster admin = the human running this (IAM user or role), in the SAME account as the roles.
  # An assumed-role session ARN is mapped back to its role ARN (role paths are not preserved).
  caller=$(aws sts get-caller-identity --query Arn --output text)
  if [[ "$caller" == *":assumed-role/"* ]]; then
    acct=$(cut -d: -f5 <<<"$caller"); role=$(cut -d/ -f2 <<<"$caller")
    caller="arn:aws:iam::$acct:role/$role"
  fi
  gh variable set CLUSTER_ADMIN_PRINCIPALS_JSON -R "$REPO" -b "{\"admin\":\"$caller\"}"
  # Optional TLS domain (bootstrap app_domain). Unset = HTTP only.
  domain=$(terraform -chdir="$B" output -raw app_domain 2>/dev/null || true)
  if [ -n "$domain" ]; then
    gh variable set APP_DOMAIN -R "$REPO" -b "$domain"
  else
    gh variable delete APP_DOMAIN -R "$REPO" >/dev/null 2>&1 || true
  fi
  if [ -f "$HOME/.ssh/wiz-exercise-mongo.pub" ]; then
    gh variable set MONGO_SSH_PUBLIC_KEY -R "$REPO" -b "$(cat "$HOME/.ssh/wiz-exercise-mongo.pub")"
  fi
fi

echo "done"
