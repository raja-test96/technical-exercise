# Requirements checklist

Status: ✅ done and verified in AWS · ⏳ implemented, verification still open · ⬜ not started
Last updated: 2026-12-02 (V6 scheduled backup verified; C4 attack simulation re-run); previously 2026-12-01, after the second deployment and a full re-audit in AWS account 65465*******
(evidence: [final assessment](wiz-technical-exercise-final-assessment.md), security/evidence/aws-validation-2026-11-28.txt,
security/evidence/tls-validation-2026-12-01.txt)

## VM / MongoDB
| # | Requirement | Implementation | Status |
|---|---|---|---|
| V1 | Outdated Linux | Ubuntu 20.04 AMI (`include_deprecated`) | ✅ |
| V2 | SSH public | SG 22/tcp 0.0.0.0/0 `[W3]` | ✅ |
| V3 | Over-permissive CSP role (create VMs) | `ec2:*` + `iam:PassRole *` `[W4]` | ✅ |
| V4 | Outdated MongoDB | 4.4.29 pinned + held. Bootstrap tested in an Ubuntu 20.04 container | ✅ |
| V5 | K8s-only network access + DB auth | SG source = EKS cluster SG; `authorization: enabled`; least-privilege app user (tested) | ✅ |
| V6 | Daily automated backup to object storage | systemd timer `OnCalendar=*-*-* 02:00:00 UTC` → `mongo-backup.sh` → S3. Verified 2026-12-01: timer active (next 2026-12-02 02:02 UTC); boot-time run and a run through the same systemd unit uploaded to S3; the 18:23 UTC dump is publicly downloadable and contains 5 users' e-mails + bcrypt hashes. **Scheduled run verified 2026-12-02:** timer LAST 02:05:14 UTC uploaded `mongodb-20261202T020514Z.archive.gz` (2,219 bytes), anonymously listable ([evidence](../security/evidence/g1-g2-verification-2026-12-02.txt)) | ✅ |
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
| C4 | Demonstrate impact | Config NON_COMPLIANT ×7, GuardDuty S3 anonymous access, Security Hub S3.2/EC2.18/EC2.9/EKS.1, CloudTrail data events, EKS audit log, 2 alarms in ALARM (2026-11-28). Re-checked 2026-12-01: findings present; `UnauthorizedAPICalls` was stuck in ALARM from log-delivery KMS denials (fixed by KMS `LogDeliveryRoles`, see troubleshooting #15). **Attack simulation re-run 2026-12-02** on the current deployment: anonymous dump read (8 hashes), SA-token secret reads in the EKS audit log, boundary denials in CloudTrail, `AuditTamperAttempts` → ALARM ([evidence](../security/evidence/g3-attack-simulation-2026-12-02.txt)) | ✅ |

## Bonus (not required)
| # | Item | Implementation | Status |
|---|---|---|---|
| B1 | HTTPS on a subdomain (remediates E2) | Route 53 `lab.todo.college` + ACM + `ingress-tls.yaml`; HTTP→301; TLS 1.2/1.3 only | ✅ 2026-12-01 ([evidence](../security/evidence/tls-validation-2026-12-01.txt)) |
| B2 | Deploy to any account (CloudLabs) | `scripts/bootstrap.sh`, `scripts/preflight.sh` | ✅ code; not yet run in a second account |
| B3 | One-command rebuild | infra apply starts the app workflow | ✅ 2026-12-01 |

## Presentation
| # | Requirement | Status |
|---|---|---|
| P1 | Slides + live walkthrough. The brief says "leveraging the provided template"; none was received, so this is our own deck. **Confirm with the recruiter** | ⏳ docs/presentation.md + deck |
| P2 | Approach, challenges, weaknesses, value of tooling | ✅ docs/interview-qa.md, troubleshooting.md, security/* |
