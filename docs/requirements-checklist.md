# Requirements checklist

Status: ✅ done and verified · 🟡 implemented, not yet verified in AWS · ⬜ not started
Last updated: 2026-11-28 (Phases 1–4 + pipelines/docs; AWS deployment pending valid credentials)

## VM / MongoDB
| # | Requirement | Implementation | Status |
|---|---|---|---|
| V1 | Outdated Linux | Ubuntu 20.04 AMI (`include_deprecated`) | 🟡 |
| V2 | SSH public | SG 22/tcp 0.0.0.0/0 `[W3]` | 🟡 |
| V3 | Over-permissive CSP role (create VMs) | `ec2:*` + `iam:PassRole *` `[W4]` | 🟡 |
| V4 | Outdated MongoDB | 4.4.29 pinned + held. Bootstrap tested in an Ubuntu 20.04 container | ✅ local / 🟡 AWS |
| V5 | K8s-only network access + DB auth | SG source = EKS cluster SG; `authorization: enabled`; least-privilege app user (tested) | ✅ auth / 🟡 SG |
| V6 | Daily automated backup to object storage | systemd timer 02:00 UTC → `mongo-backup.sh` → S3 (tested with stubbed S3) | ✅ local / 🟡 AWS |
| V7 | Bucket public read + list | bucket policy `Principal:*` Get/List `[W5]` | 🟡 |
| V8 | App uses this MongoDB | `MONGODB_URI` → VM private IP | 🟡 |

## Kubernetes / app
| # | Requirement | Implementation | Status |
|---|---|---|---|
| K1 | Cluster in private subnet | nodes + control-plane ENIs in private subnets | 🟡 |
| K2 | Mongo via K8s env var | `env.MONGODB_URI` from Secret `tasky-secrets` | 🟡 |
| K3 | Rebuilt container image | multi-stage Dockerfile, CVEs 92 → 0 | ✅ |
| K4 | `wizexercise.txt` with name, proven in running container | Dockerfile `RUN printf … > /app/wizexercise.txt`; verified locally in image + running container; CI + `verify-deployment.sh` check it | ✅ local / 🟡 EKS |
| K5 | Cluster-wide admin for the app | ClusterRoleBinding → `cluster-admin` `[W6]` | 🟡 |
| K6 | Ingress + CSP load balancer | Ingress class `alb` → AWS LB Controller → ALB | 🟡 |
| K7 | kubectl demo | [demo-guide.md](demo-guide.md) | 🟡 |
| K8 | Web app works + data in DB | local E2E ✅ (signup/login/CRUD/persistence/direct DB query) | ✅ local / 🟡 AWS |

## DevSecOps
| # | Requirement | Implementation | Status |
|---|---|---|---|
| D1 | Code in VCS | GitHub `raja-test96/wiz-technical-exercise` (public) | see below |
| D2 | IaC pipeline | `.github/workflows/infra.yml`: fmt, validate, shellcheck, Checkov (gate), Trivy config, plan, approval-gated apply, ordered destroy | 🟡 (lint ✅ actionlint) |
| D3 | App build/push/deploy pipeline | `.github/workflows/app.yml`: vet, test (-race), govulncheck, build, wizexercise check, Trivy (gate), SBOM, Checkov K8s, ECR push, deploy, verify | 🟡 |
| D4 | Repo controls + IaC/image scanning | branch protection, required checks + review, environments, secret scanning + push protection, Dependabot, CodeQL, gitleaks, OIDC, SHA-pinned actions | 🟡 |
| D5 | Simulated attack (optional) | [demo-guide.md §6](demo-guide.md) | ⬜ |

## Cloud-native security
| # | Requirement | Implementation | Status |
|---|---|---|---|
| C1 | Control-plane audit logging | CloudTrail multi-region + log validation + KMS + CWL; EKS api/audit/authenticator logs | 🟡 |
| C2 | ≥1 preventative control | permissions boundary on VM role; EBS default encryption; PSA baseline; ECR immutable tags; S3 TLS-only; CI gates | 🟡 |
| C3 | ≥1 detective control | Config (10 rules), GuardDuty (EKS audit), Inspector (EC2/ECR), Security Hub FSBP, CloudWatch alarms, VPC flow logs | 🟡 |
| C4 | Demonstrate impact | [demo-guide.md §5](demo-guide.md) | ⬜ |

## Presentation
| # | Requirement | Status |
|---|---|---|
| P1 | Slides + live walkthrough (no template supplied; own deck) | ⬜ after deployment |
| P2 | Approach, challenges, weaknesses, value of tooling | ⬜ after deployment (inputs: troubleshooting.md, security/*) |
