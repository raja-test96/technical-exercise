# Requirements checklist

Status: ✅ done and verified in AWS · ⬜ not started
Last updated: 2026-11-28, after deployment + validation in AWS account 65465******* (evidence: security/evidence/aws-validation-2026-11-28.txt)

## VM / MongoDB
| # | Requirement | Implementation | Status |
|---|---|---|---|
| V1 | Outdated Linux | Ubuntu 20.04 AMI (`include_deprecated`) | ✅ |
| V2 | SSH public | SG 22/tcp 0.0.0.0/0 `[W3]` | ✅ |
| V3 | Over-permissive CSP role (create VMs) | `ec2:*` + `iam:PassRole *` `[W4]` | ✅ |
| V4 | Outdated MongoDB | 4.4.29 pinned + held. Bootstrap tested in an Ubuntu 20.04 container | ✅ |
| V5 | K8s-only network access + DB auth | SG source = EKS cluster SG; `authorization: enabled`; least-privilege app user (tested) | ✅ |
| V6 | Daily automated backup to object storage | systemd timer (next run 2026-11-29 02:04 UTC) → `mongo-backup.sh` → S3. Verified: timer active, boot-time and on-demand runs uploaded to S3. First *scheduled* run not yet observed: check `journalctl -u mongo-backup` after 02:04 UTC | ✅ |
| V7 | Bucket public read + list | bucket policy `Principal:*` Get/List `[W5]` | ✅ |
| V8 | App uses this MongoDB | `MONGODB_URI` → VM private IP | ✅ |

## Kubernetes / app
| # | Requirement | Implementation | Status |
|---|---|---|---|
| K1 | Cluster in private subnet | nodes + control-plane ENIs in private subnets | ✅ |
| K2 | Mongo via K8s env var | `env.MONGODB_URI` from Secret `tasky-secrets` | ✅ |
| K3 | Rebuilt container image | multi-stage Dockerfile, CVEs 92 → 0 | ✅ |
| K4 | `wizexercise.txt` with name, proven in running container | Dockerfile `RUN printf … > /app/wizexercise.txt`; verified locally in image + running container; CI + `verify-deployment.sh` check it | ✅ |
| K5 | Cluster-wide admin for the app | ClusterRoleBinding → `cluster-admin` `[W6]` | ✅ |
| K6 | Ingress + CSP load balancer | Ingress class `alb` → AWS LB Controller → ALB | ✅ |
| K7 | kubectl demo | [demo-guide.md](demo-guide.md) | ✅ |
| K8 | Web app works + data in DB | local E2E ✅ (signup/login/CRUD/persistence/direct DB query) | ✅ |

## DevSecOps
| # | Requirement | Implementation | Status |
|---|---|---|---|
| D1 | Code in VCS | GitHub `raja-test96/technical-exercise` (public) | ✅ |
| D2 | IaC pipeline | `.github/workflows/infra.yml`: fmt, validate, shellcheck, Checkov (gate), Trivy config, plan, approval-gated apply, ordered destroy | ✅ |
| D3 | App build/push/deploy pipeline | `.github/workflows/app.yml`: vet, test (-race), govulncheck, build, wizexercise check, Trivy (gate), SBOM, Checkov K8s, ECR push, deploy, verify | ✅ |
| D4 | Repo controls + IaC/image scanning | branch protection, required checks + review, environments, secret scanning + push protection, Dependabot, CodeQL, gitleaks, OIDC, SHA-pinned actions | ✅ |
| D5 | Simulated attack (optional) | boundary denials from the VM, SA-token abuse from the pod, anonymous backup download: all detected | ✅ |

## Cloud-native security
| # | Requirement | Implementation | Status |
|---|---|---|---|
| C1 | Control-plane audit logging | CloudTrail multi-region + log validation + KMS + CWL; EKS api/audit/authenticator logs | ✅ |
| C2 | ≥1 preventative control | permissions boundary on VM role; EBS default encryption; PSA baseline; ECR immutable tags; S3 TLS-only; CI gates | ✅ |
| C3 | ≥1 detective control | Config (10 rules), GuardDuty (EKS audit), Inspector (EC2/ECR), Security Hub FSBP, CloudWatch alarms, VPC flow logs | ✅ |
| C4 | Demonstrate impact | Config NON_COMPLIANT ×7, GuardDuty S3 anonymous access, Security Hub S3.2/EC2.18/EC2.9/EKS.1, CloudTrail data events, EKS audit log, 2 alarms in ALARM | ✅ |

## Presentation
| # | Requirement | Status |
|---|---|---|
| P1 | Slides + live walkthrough (no template supplied; own deck) | ✅ docs/presentation.md + deck |
| P2 | Approach, challenges, weaknesses, value of tooling | ✅ docs/interview-qa.md, troubleshooting.md, security/* |
