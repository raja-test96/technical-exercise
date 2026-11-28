# Wiz Technical Exercise v4 — Tasky on AWS (EKS + MongoDB VM)

A two-tier web application deployed to AWS with **intentional security weaknesses**, built
end-to-end with Terraform and GitHub Actions, plus the preventative and detective controls
that catch those weaknesses.

> ⚠️ **Intentionally vulnerable lab.** Several resources are deliberately misconfigured as
> required by the exercise (public SSH, over-permissive IAM, public backups, cluster-admin
> app). Deploy only into an isolated, disposable AWS account and tear it down afterwards.
> Every intentional weakness is tagged `INTENTIONAL` / `[W1]`–`[W6]` in the code.

## Architecture

```
Internet ──► ALB (public subnets; created by AWS Load Balancer Controller from the Ingress)
               │  HTTP :80 → pod IPs
   ┌────────── VPC 10.0.0.0/16 · 2 AZs ─────────────────────────────────────────────┐
   │ Public subnets   : ALB · NAT GW · MongoDB VM (Ubuntu 20.04, MongoDB 4.4, SSH 0.0.0.0/0)
   │ Private subnets  : EKS managed nodes (AL2023, t3.medium ×2) → tasky pods ×2
   │                    pods ──TCP 27017 (SG: EKS cluster SG only)──► MongoDB VM
   └────────────────────────────────────────────────────────────────────────────────┘
   MongoDB VM ── systemd timer 02:00 UTC: mongodump | gzip ──► S3 backups (public read + list)
   ECR (immutable tags, scan on push) · Secrets Manager · KMS CMK · CloudTrail · Config
   GuardDuty (EKS audit logs) · Inspector v2 · Security Hub (FSBP) · CloudWatch alarms
```

Details: [docs/architecture.md](docs/architecture.md)

| Layer | Implementation |
|---|---|
| App | [Tasky](application/tasky) (Go/Gin + MongoDB), rebuilt image with `/app/wizexercise.txt` |
| Container | Multi-stage Dockerfile, Go 1.27 → Alpine 3.24, non-root UID 10001 |
| Kubernetes | Amazon EKS in private subnets, access entries (API auth mode), KMS-encrypted Secrets, control-plane audit logs |
| Ingress | `Ingress` (class `alb`) → AWS Load Balancer Controller (Pod Identity) → internet-facing ALB |
| Database | EC2 Ubuntu 20.04 + MongoDB 4.4.29 with auth; creds from Secrets Manager at boot |
| Backups | `mongodump` daily (systemd timer) → S3 (public read/list as required) |
| IaC | Terraform ≥1.10, own modules, S3 remote state with native locking |
| CI/CD | GitHub Actions + OIDC (no AWS keys); `infra` (approval-gated) and `app` pipelines |
| Security | Checkov, Trivy, govulncheck, CodeQL, gitleaks, Dependabot, secret scanning, branch protection; CloudTrail, Config rules, GuardDuty, Inspector, Security Hub, permissions boundary, PSA |

## Repository layout

```
application/tasky/        Go app (upstream Tasky + minimal fixes), Dockerfile, unit tests
database/installation/    MongoDB VM bootstrap (runs from EC2 user-data)
database/backup/          mongo-backup.sh (daily dump → S3)
database/test/            offline test harness for the two scripts (Ubuntu 20.04 container)
infrastructure/terraform/
  bootstrap/              state bucket + GitHub OIDC provider + 3 pipeline roles (run once)
  environments/dev/       the lab environment (wires the modules together)
  modules/                network · eks · mongodb-vm · backup-bucket · ecr · security
kubernetes/               namespace (PSA) · rbac (cluster-admin) · configmap · deployment · service · ingress
scripts/                  install-platform · deploy-app · verify-deployment · teardown · configure-github
.github/workflows/        infra.yml · app.yml · security.yml  (+ dependabot.yml)
security/                 threat model, findings (W1–W6 + app), remediation, scan evidence
docs/                     architecture, deployment guide, troubleshooting, demo guide, checklist
```

## Quick start

Full procedure: [docs/deployment-guide.md](docs/deployment-guide.md)

```bash
# 0. prerequisites: terraform >=1.10, aws cli v2, kubectl, helm, docker, gh
# 1. one-time bootstrap (state bucket, GitHub OIDC, pipeline roles)
terraform -chdir=infrastructure/terraform/bootstrap init && terraform -chdir=infrastructure/terraform/bootstrap apply
scripts/configure-github.sh --variables          # environments, branch protection, Actions variables

# 2. infrastructure (or push to main and approve the `infra-production` deployment)
ssh-keygen -t ed25519 -f ~/.ssh/wiz-exercise-mongo -N ''
cd infrastructure/terraform/environments/dev
#   create local.auto.tfvars with ssh_public_key + cluster_admin_principal_arns (see deployment guide)
terraform init -backend-config="bucket=$(terraform -chdir=../../bootstrap output -raw state_bucket)"
terraform apply
cd - && scripts/install-platform.sh

# 3. application (or push to main → `app` pipeline)
scripts/deploy-app.sh <account>.dkr.ecr.us-east-1.amazonaws.com/tasky:<git-sha>
scripts/verify-deployment.sh

# 4. teardown
scripts/teardown.sh
```

## Proving the exercise requirements

| Requirement | How to show it |
|---|---|
| `wizexercise.txt` in the image | `docker run --rm --entrypoint cat <image> /app/wizexercise.txt` |
| …and in the running container | `kubectl -n tasky exec deploy/tasky -- cat /app/wizexercise.txt` |
| Mongo via K8s env var | `kubectl -n tasky get deploy tasky -o jsonpath='{.spec.template.spec.containers[0].env}'` |
| App is cluster-admin | `kubectl auth can-i '*' '*' --as=system:serviceaccount:tasky:tasky` → `yes` |
| Data is in MongoDB | `ssh` to VM → `mongo -u admin -p … --authenticationDatabase admin go-mongodb --eval 'db.todos.find()'` |
| Backups public | `curl "https://<bucket>.s3.amazonaws.com/?list-type=2&prefix=backups/"` (no credentials) |

More: [docs/demo-guide.md](docs/demo-guide.md)

## Security

- Intentional weaknesses and their detection: [security/security-findings.md](security/security-findings.md)
- Attack path: [security/threat-model.md](security/threat-model.md)
- How to fix each one: [security/remediation.md](security/remediation.md)

## Upstream

Application: [jeffthorne/tasky](https://github.com/jeffthorne/tasky) (MIT), originally
[dogukanozdemir/golang-todo-mongodb](https://github.com/dogukanozdemir/golang-todo-mongodb).
Changes made for this exercise are listed in [application/tasky/CHANGES.md](application/tasky/CHANGES.md).
