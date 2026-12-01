#!/usr/bin/env bash
# Deploys Tasky to EKS. Used by the app pipeline and for local runs.
#
#   scripts/deploy-app.sh <full-image-ref>     e.g. 123.dkr.ecr.us-east-1.amazonaws.com/tasky:3f2a1c9
#
# Env (optional; otherwise read from Terraform outputs):
#   AWS_REGION, CLUSTER_NAME, APP_SECRET_NAME
#   APP_DOMAIN  optional (GitHub variable). If an ISSUED ACM certificate exists for it, the
#               Ingress is HTTPS (ingress-tls.yaml) and the domain is pointed at the ALB.
set -euo pipefail

IMAGE="${1:?usage: deploy-app.sh <image-ref>}"
ROOT=$(cd "$(dirname "$0")/.." && pwd)
K8S="$ROOT/kubernetes"
TF_DIR="$ROOT/infrastructure/terraform/environments/dev"
tfout() { terraform -chdir="$TF_DIR" output -raw "$1"; }

REGION="${AWS_REGION:-$(tfout region)}"
CLUSTER="${CLUSTER_NAME:-$(tfout cluster_name)}"
SECRET_NAME="${APP_SECRET_NAME:-$(tfout tasky_app_secret_name)}"
APP_DOMAIN="${APP_DOMAIN:-}"

# TLS only if Terraform issued a certificate (it does so only once the domain is delegated).
CERT_ARN=""
if [ -n "$APP_DOMAIN" ]; then
  CERT_ARN=$(aws acm list-certificates --region "$REGION" --certificate-statuses ISSUED \
    --query "CertificateSummaryList[?DomainName=='$APP_DOMAIN'].CertificateArn | [0]" --output text)
  [ "$CERT_ARN" = "None" ] && CERT_ARN=""
  [ -n "$CERT_ARN" ] || echo "note: no issued certificate for $APP_DOMAIN yet - deploying HTTP only"
fi

aws eks update-kubeconfig --region "$REGION" --name "$CLUSTER" >/dev/null

echo "==> namespace, RBAC, config"
kubectl apply -f "$K8S/namespace.yaml"
kubectl apply -f "$K8S/rbac.yaml"
kubectl apply -f "$K8S/configmap.yaml"

echo "==> syncing tasky-secrets from AWS Secrets Manager ($SECRET_NAME)"
# Values are piped straight into kubectl and never echoed.
SECRET_JSON=$(aws secretsmanager get-secret-value --region "$REGION" --secret-id "$SECRET_NAME" \
  --query SecretString --output text)
# Passed via the environment (not argv, which is visible in the process list).
SECRET_JSON="$SECRET_JSON" python3 - <<'PY' | kubectl apply -f - >/dev/null
import base64, json, os
s = json.loads(os.environ["SECRET_JSON"])
b64 = lambda v: base64.b64encode(v.encode()).decode()
print(json.dumps({
  "apiVersion": "v1", "kind": "Secret", "type": "Opaque",
  "metadata": {"name": "tasky-secrets", "namespace": "tasky",
               "labels": {"app.kubernetes.io/name": "tasky"}},
  "data": {"MONGODB_URI": b64(s["MONGODB_URI"]), "SECRET_KEY": b64(s["SECRET_KEY"])},
}))
PY
unset SECRET_JSON
echo "secret/tasky-secrets configured"

echo "==> deployment ($IMAGE), service, ingress"
sed "s|TASKY_IMAGE|$IMAGE|" "$K8S/deployment.yaml" | kubectl apply -f -
kubectl apply -f "$K8S/service.yaml"
if [ -n "$CERT_ARN" ]; then
  sed "s|ACM_CERT_ARN|$CERT_ARN|" "$K8S/ingress-tls.yaml" | kubectl apply -f -
else
  kubectl apply -f "$K8S/ingress.yaml"
fi
# Pick up a rotated secret even when the image is unchanged.
kubectl -n tasky annotate deploy/tasky "wiz-exercise/secret-synced-at=$(date -u +%FT%TZ)" --overwrite >/dev/null

kubectl -n tasky rollout status deploy/tasky --timeout=300s

echo "==> waiting for the ALB hostname"
for _ in $(seq 1 60); do
  HOST=$(kubectl -n tasky get ingress tasky -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
  [ -n "$HOST" ] && break
  sleep 10
done
[ -n "${HOST:-}" ] || { echo "ingress has no hostname yet"; kubectl -n tasky describe ingress tasky; exit 1; }
echo "ALB: http://$HOST"
echo "$HOST" > "$ROOT/.alb-hostname"

URL="http://$HOST"
if [ -n "$CERT_ARN" ]; then
  echo "==> pointing $APP_DOMAIN at the ALB (Route 53 alias record)"
  ZONE_ID=$(aws route53 list-hosted-zones-by-name --dns-name "$APP_DOMAIN" --max-items 1 \
    --query "HostedZones[?Name=='${APP_DOMAIN}.'].Id | [0]" --output text)
  ALB_ZONE=$(aws elbv2 describe-load-balancers --region "$REGION" \
    --query "LoadBalancers[?DNSName=='$HOST'].CanonicalHostedZoneId | [0]" --output text)
  CHANGE=$(aws route53 change-resource-record-sets --hosted-zone-id "$ZONE_ID" --query ChangeInfo.Id --output text \
    --change-batch "{\"Changes\":[{\"Action\":\"UPSERT\",\"ResourceRecordSet\":{\"Name\":\"$APP_DOMAIN\",\"Type\":\"A\",
      \"AliasTarget\":{\"HostedZoneId\":\"$ALB_ZONE\",\"DNSName\":\"dualstack.$HOST\",\"EvaluateTargetHealth\":false}}}]}")
  aws route53 wait resource-record-sets-changed --id "$CHANGE"
  URL="https://$APP_DOMAIN"
fi
echo "$URL" > "$ROOT/.app-url"
echo "App: $URL"
