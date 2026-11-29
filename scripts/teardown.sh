#!/usr/bin/env bash
# Destroys the lab in the right order.
#   The ALB and its security groups are created by the AWS Load Balancer Controller, not by
#   Terraform. If the cluster is destroyed first they are orphaned and block VPC deletion,
#   so remove the Ingress (and wait for the ALB to disappear) before `terraform destroy`.
#
# Usage: scripts/teardown.sh [--yes]
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TF_DIR="$ROOT/infrastructure/terraform/environments/dev"
tfout() { terraform -chdir="$TF_DIR" output -raw "$1" 2>/dev/null || true; }

REGION=$(tfout region); CLUSTER=$(tfout cluster_name); VPC_ID=$(tfout vpc_id)

if [ "${1:-}" != "--yes" ]; then
  read -r -p "Destroy EVERYTHING in cluster '$CLUSTER' / VPC '$VPC_ID'? Type 'destroy': " ans
  [ "$ans" = "destroy" ] || { echo "aborted"; exit 1; }
fi

# Optional TLS: remove the domain's alias record first, so it never dangles at a deleted ALB.
# (The hosted zone itself belongs to the bootstrap stack and is kept.)
DOMAIN="${APP_DOMAIN:-${TF_VAR_app_domain:-}}"
if [ -n "$DOMAIN" ]; then
  ZONE_ID=$(aws route53 list-hosted-zones-by-name --dns-name "$DOMAIN" --max-items 1 \
    --query "HostedZones[?Name=='${DOMAIN}.'].Id | [0]" --output text 2>/dev/null || true)
  if [ -n "$ZONE_ID" ] && [ "$ZONE_ID" != "None" ]; then
    REC=$(aws route53 list-resource-record-sets --hosted-zone-id "$ZONE_ID" \
      --query "ResourceRecordSets[?Name=='${DOMAIN}.' && Type=='A'] | [0]" --output json)
    if [ "$REC" != "null" ]; then
      echo "==> deleting alias record $DOMAIN"
      aws route53 change-resource-record-sets --hosted-zone-id "$ZONE_ID" \
        --change-batch "{\"Changes\":[{\"Action\":\"DELETE\",\"ResourceRecordSet\":$REC}]}" >/dev/null
    fi
  fi
fi

if [ -n "$CLUSTER" ] && aws eks describe-cluster --region "$REGION" --name "$CLUSTER" >/dev/null 2>&1; then
  aws eks update-kubeconfig --region "$REGION" --name "$CLUSTER" >/dev/null
  echo "==> deleting ingress (releases the ALB)"
  kubectl delete ingress --all -A --wait=true --timeout=5m || true
  echo "==> waiting for controller-managed load balancers in $VPC_ID to be gone"
  for _ in $(seq 1 30); do
    n=$(aws elbv2 describe-load-balancers --region "$REGION" \
          --query "length(LoadBalancers[?VpcId=='$VPC_ID'])" --output text)
    [ "$n" = "0" ] && break
    sleep 10
  done
  helm uninstall aws-load-balancer-controller -n kube-system || true
fi

echo "==> terraform destroy"
terraform -chdir="$TF_DIR" destroy -auto-approve -input=false

echo "Done. The bootstrap stack (state bucket + GitHub OIDC roles) is kept on purpose."
