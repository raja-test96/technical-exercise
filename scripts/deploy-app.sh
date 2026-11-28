#!/usr/bin/env bash
# Deploys Tasky to EKS. Used by the app pipeline and for local runs.
#
#   scripts/deploy-app.sh <full-image-ref>     e.g. 123.dkr.ecr.us-east-1.amazonaws.com/tasky:3f2a1c9
#
# Env (optional; otherwise read from Terraform outputs):
#   AWS_REGION, CLUSTER_NAME, APP_SECRET_NAME
set -euo pipefail

IMAGE="${1:?usage: deploy-app.sh <image-ref>}"
ROOT=$(cd "$(dirname "$0")/.." && pwd)
K8S="$ROOT/kubernetes"
TF_DIR="$ROOT/infrastructure/terraform/environments/dev"
tfout() { terraform -chdir="$TF_DIR" output -raw "$1"; }

REGION="${AWS_REGION:-$(tfout region)}"
CLUSTER="${CLUSTER_NAME:-$(tfout cluster_name)}"
SECRET_NAME="${APP_SECRET_NAME:-$(tfout tasky_app_secret_name)}"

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
kubectl apply -f "$K8S/ingress.yaml"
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
