#!/usr/bin/env bash
# Installs cluster platform components after `terraform apply`:
#   - AWS Load Balancer Controller (Helm) using the Pod Identity role Terraform created.
# Idempotent; used by the infra pipeline and for local runs.
#
# Usage: scripts/install-platform.sh   (reads Terraform outputs from environments/dev)
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TF_DIR="$ROOT/infrastructure/terraform/environments/dev"
LBC_CHART_VERSION="${LBC_CHART_VERSION:-3.7.0}"   # appVersion v3.7.0, matches the vendored IAM policy

tfout() { terraform -chdir="$TF_DIR" output -raw "$1"; }
REGION=$(tfout region)
CLUSTER=$(tfout cluster_name)
VPC_ID=$(tfout vpc_id)

aws eks update-kubeconfig --region "$REGION" --name "$CLUSTER" >/dev/null
kubectl get nodes -o wide

helm repo add eks https://aws.github.io/eks-charts >/dev/null 2>&1 || true
helm repo update eks >/dev/null

# Nodes enforce IMDSv2 with hop limit 1, so the controller can't discover region/VPC from
# instance metadata: pass them explicitly. Credentials come from EKS Pod Identity.
helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  --namespace kube-system \
  --version "$LBC_CHART_VERSION" \
  --set clusterName="$CLUSTER" \
  --set region="$REGION" \
  --set vpcId="$VPC_ID" \
  --set serviceAccount.create=true \
  --set serviceAccount.name=aws-load-balancer-controller \
  --set replicaCount=2 \
  --wait --timeout 5m

kubectl -n kube-system rollout status deploy/aws-load-balancer-controller --timeout=180s
kubectl get ingressclass
