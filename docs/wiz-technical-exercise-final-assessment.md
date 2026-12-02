# Wiz Technical Exercise v4: final assessment

**Audit date:** 2026-12-01, 18:05–18:20 UTC.
**Environment:** AWS us-east-1, personal account `65465*******`, deployment from 2026-12-01 (commit `4023c5d`).
**Source of truth:** `Wiz_Tech_Exercise_V4_(1).docx`, re-read in full for this audit.
**Method:** live, read-only checks against AWS, EKS, the VM (SSH, read-only queries), GitHub and DNS/TLS, plus a review of every repository file and document.
**Writes during the audit:** two smoke-test users and their todos, created *through the application* to test it. The todos were deleted through the app; the users remain, because the app has no delete-user API.

Status key: **PASS** implemented and validated live · **PARTIAL** implemented but incomplete or not fully validated ·
**FAIL** not implemented or failed · **NOT VERIFIED** couldn't confirm · **OPTIONAL** optional item.

---

## 1. Executive summary

Every **mandatory** technical requirement in the brief is implemented and was **validated live today**.
- The two-tier app works end to end over HTTPS.
- MongoDB 4.4.29 runs on Ubuntu 20.04 with authentication, reachable only from the cluster.
- The app has cluster-admin.
- The backup bucket can be listed and downloaded anonymously.
- Both pipelines and the repository controls work.
- CloudTrail and EKS audit logs are on, and the preventative and detective controls produce real findings.

**Two items are not fully met.** Neither is a missing feature, but both are the kind a panel probes:

| # | Gap | Severity | Status |
|---|---|---|---|
| G1 | **Daily backup never observed running on schedule.** The timer is configured and the boot-time run uploaded to S3, but no 02:00 UTC run has happened in any deployment. The only backup (15:16 UTC) was taken **before the app wrote any data**, so the public dump shows an empty database | High | PARTIAL |
| G2 | **The `UnauthorizedAPICalls` alarm is stuck in ALARM because of our own configuration.** Three AWS log-delivery identities get `kms:GenerateDataKey AccessDenied` about every 5 minutes. Logs are still delivered, but the alarm is a permanent false positive, so it can't demonstrate a real event | High (detective-control quality) | PARTIAL |

Other items to settle before the interview:
- **The brief mentions "the provided template" for the presentation.** None had been received at audit time; ask the recruiter. (Since resolved: the template was supplied, and the recruiter confirmed the demo runs from the personal AWS account.)
- **Several documents are stale** (old resource IDs, HTTPS missing from the deck and architecture doc).
- **Security hygiene in the account:** the root user is signed in to the console right now.

**Readiness:** ready to present once G1 and G2 are closed and the documents are refreshed. That needs about 1–2 hours of work and one approval for a small infrastructure change.

### Summary table

| Category | Total requirements | PASS | PARTIAL | FAIL | NOT VERIFIED |
|---|---:|---:|---:|---:|---:|
| Application | 5 | 5 | 0 | 0 | 0 |
| AWS infrastructure | 4 | 4 | 0 | 0 | 0 |
| Kubernetes | 7 | 7 | 0 | 0 | 0 |
| MongoDB and backups | 6 | 5 | 1 | 0 | 0 |
| DevSecOps | 6 (+1 optional) | 6 | 0 | 0 | 0 |
| Cloud security | 4 (+1 optional) | 3 | 1 | 0 | 0 |
| Documentation | 14 | 5 | 9 | 0 | 0 |
| TLS enhancement | 7 | 7 | 0 | 0 | 0 |
| **Total** | **53** | **42** | **11** | **0** | **0** |

Optional items: attack simulation (done 2026-11-28 on the previous deployment of the same code) and CI/CD security (done). Both are graded OPTIONAL, not counted.

---

## 2. Original assignment requirements (from the .docx)

**Overall**
- deploy a two-tier web app (front end and database) using cloud services with intentional weaknesses
- automate the infrastructure build and app deployment with DevOps tools
- add security controls before production
- a 45-minute presentation and demo, using "the provided template", mixing slides with a live walkthrough
- show the infrastructure working, the approach and challenges, the weak configurations and their consequences, and the value of security tooling
- the cloud account: the recruiter confirmed the personal AWS account can be used for the demo

**Web app environment**
- a containerised app whose image *you* build, exposed through a load balancer to the internet
- a VM running outdated MongoDB that the app uses
- the database backed up to a cloud storage bucket
- IaC allowed

**VM / MongoDB**
- outdated Linux
- SSH exposed to the internet
- overly permissive cloud permissions (e.g. can create VMs)
- outdated MongoDB
- access limited to Kubernetes network only, with database authentication
- automatic **daily** backups to object storage
- storage allows **public read and public listing**

**Web app on Kubernetes**
- the cluster in a private subnet
- MongoDB access through a Kubernetes environment variable
- the image contains `wizexercise.txt` with your name; show how it got in and prove it exists in the running container
- the app has a cluster-wide admin role
- exposed through a Kubernetes Ingress and the cloud provider's load balancer
- demonstrate `kubectl`
- demonstrate the web app and prove the data is in the database

**Dev(Sec)Ops**
- code and configuration in a VCS
- ≥2 pipelines: an IaC deploy pipeline, and a build → push to registry → K8s deploy pipeline
- security controls on the repository, plus IaC and image scanning before deployment
- optional: an attack simulation

**Cloud native security**
- control-plane audit logging
- ≥1 preventative control (must)
- ≥1 detective control (should)
- demonstrate the tools and their impact
- optional: security in the CI/CD phases

---

## 3. Requirement-by-requirement compliance checklist

### Application

| ID | Requirement | Implementation / file | Validation performed (2026-12-01) | Result | Status |
|---|---|---|---|---|---|
| A1 | Two-tier web app (front end + DB) | Tasky (Go/Gin) on EKS + MongoDB VM | Full signup → login → create → list → delete flow over HTTPS | all 200; data returned | PASS |
| A2 | Containerised app, image **built by you** | `application/tasky/Dockerfile` (multi-stage), `app.yml` | Running image tag = `4023c5d…` = git commit; `wizexercise.txt` shows the same commit and build time 17:41 UTC; image pushed to own ECR 17:44 | built by own pipeline from source | PASS |
| A3 | Exposed via a load balancer to the internet | Ingress → ALB `k8s-tasky-tasky-435641182a-709185523` | ALB `internet-facing`, `active`; both targets `healthy`; HTTPS 200 from outside AWS | reachable | PASS |
| A4 | Demonstrate the web app and prove the data is in the DB | `docs/demo-guide.md` | Created 2 todos via HTTPS, then queried MongoDB **directly on the VM**: user document (bcrypt hash) and both todos present; delete-one and clear-all confirmed through the app | data in MongoDB | PASS |
| A5 | App uses the MongoDB on the VM | Secret `tasky-secrets` → `MONGODB_URI` | URI inside the running pod: `mongodb://tasky:****@10.0.0.252:27017/go-mongodb?authSource=admin`; 10.0.0.252 = VM private IP | matches | PASS |

### AWS infrastructure (VM requirements)

| ID | Requirement | Implementation | Validation | Result | Status |
|---|---|---|---|---|---|
| I1 | VM uses an **outdated Linux** **[W1]** | `modules/mongodb-vm` AMI filter focal, `include_deprecated` | `lsb_release`: Ubuntu 20.04.6 LTS (standard support ended May 2025); kernel 5.15.0-1084; OpenSSH 8.2p1; AMI `ubuntu-focal-20.04-…-20250624` | outdated | PASS |
| I2 | **SSH exposed to the internet** **[W3]** | SG rule 22/tcp `0.0.0.0/0` | SG rules read; `nc` from the internet to 22 → open | open | PASS |
| I3 | **Overly permissive** cloud permissions, e.g. create VMs **[W4]** | `wiz-exercise-mongodb-role`: `ec2:*`, `iam:PassRole/ListRoles/ListInstanceProfiles *` | Policy read; IMDS on the VM returns role `wiz-exercise-mongodb-role`; IAM simulation (role + boundary) `RunInstances` t3.micro → **allowed** | can create VMs | PASS |
| I4 | Built with IaC | Terraform `infrastructure/terraform` | infra runs `46674100308` (full build) and `46704445536` (TLS) succeeded | automated | PASS |

### Kubernetes

| ID | Requirement | Implementation | Validation | Result | Status |
|---|---|---|---|---|---|
| K1 | Cluster in a **private subnet** | node group + control-plane ENIs in `10.0.10.0/23`, `10.0.12.0/23` | Subnets `MapPublicIpOnLaunch=False`, default route → **NAT** (no IGW); nodes have **no external IP**. Note: API endpoint is public (accepted risk E1) | private | PASS |
| K2 | Mongo access via a **K8s env var** | `deployment.yaml` env `MONGODB_URI` ← `secretKeyRef tasky-secrets` | Deployment spec read; value present in the running pod | yes | PASS |
| K3 | Image contains `wizexercise.txt` with **your name** | Dockerfile `RUN printf … > /app/wizexercise.txt` | `kubectl exec … cat` → `Name: Raja` | yes | PASS |
| K4 | Show **how** it got in and that it **exists in the running container** | README, end-to-end doc §5; CI step "Verify wizexercise.txt is in the image"; `verify-deployment.sh` | `kubectl exec` today; also checked in every pipeline run | yes | PASS |
| K5 | App has a **cluster-wide admin** role **[W6]** | `rbac.yaml` ClusterRoleBinding `tasky-cluster-admin` → `cluster-admin` | `kubectl auth can-i '*' '*' --as=system:serviceaccount:tasky:tasky` → **yes**; `get secrets -A` → yes | yes | PASS |
| K6 | Exposed via **Ingress + CSP load balancer** | `ingress.yaml` / `ingress-tls.yaml`, AWS LB Controller v3.7.0 | Ingress has ALB address; controller 2/2; target health `healthy` ×2 | yes | PASS |
| K7 | Be able to demonstrate **kubectl** | access entries; `docs/demo-guide.md` | All kubectl commands in this audit ran as `test-user` | ready | PASS |

### MongoDB and backups

| ID | Requirement | Implementation | Validation | Result | Status |
|---|---|---|---|---|---|
| M1 | **Outdated MongoDB** **[W2]** | 4.4.29 pinned + `apt-mark hold` | `mongod --version` → v4.4.29 (EOL Feb 2024); 6 packages held | outdated | PASS |
| M2 | Access restricted to **Kubernetes network only** | SG 27017 source = EKS cluster SG `sg-0780…` only | SG rules read; `nc` from the internet to 27017 → **not reachable**; the app pods connect successfully | restricted | PASS |
| M3 | **DB authentication** required | `security.authorization: enabled`; users admin/tasky/backup | `mongo` without credentials → `command aggregate requires authentication` | enforced | PASS |
| M4 | **Automatic daily** backup to object storage | systemd `mongo-backup.timer` `OnCalendar=*-*-* 02:00:00 UTC`, `Persistent=true`, ±5 min → `mongo-backup.sh` → S3 | Timer active, **NEXT 2026-12-02 02:02:54 UTC, LAST n/a**; journal shows the boot-time run uploaded `mongodb-20261201T151606Z.archive.gz` (1,354 bytes) at 15:16 UTC. **No scheduled run observed in any deployment**, and that archive predates the app's data | configured, script works, schedule not yet proven | **PARTIAL** (G1) |
| M5 | Storage allows **public read** **[W5]** | bucket policy `IntentionalWeaknessPublicRead` | Anonymous `GET` of the archive → **200**, valid gzip | yes | PASS |
| M6 | Storage allows **public listing** **[W5]** | `IntentionalWeaknessPublicList` | Anonymous `?list-type=2` → **200**, key listed | yes | PASS |

### DevSecOps

| ID | Requirement | Implementation | Validation | Result | Status |
|---|---|---|---|---|---|
| D1 | Code and config in **VCS** | GitHub `raja-test96/technical-exercise` (public) | Local `main` = `origin/main` (`1a97590`); no repo secrets | yes | PASS |
| D2 | **IaC pipeline** deploys securely | `infra.yml`: Checkov (blocking) → preflight → plan (read-only role) → **approval** → apply (OIDC) | Runs 46674100308 and 46704445536 succeeded; env `infra-production` has `required_reviewers` + main-only | yes | PASS |
| D3 | **App pipeline**: build → push to registry → trigger K8s deploy | `app.yml`: test → build → Trivy → push to ECR → `deploy-app.sh` → verify | Run 46705398837 succeeded (started automatically by the infra apply) | yes | PASS |
| D4 | **Repository** security controls | branch protection, environments, secret scanning + push protection, Dependabot, CodeQL, gitleaks, read-only token | Read via the GitHub API: 5 required checks, 1 review, linear history, no force push; push protection enabled; default token `read`; 0 open Dependabot alerts | yes | PASS |
| D5 | **IaC scanning before deployment** | Checkov blocking in `static-analysis`; `apply` needs it | Job order in every run; 9 open Trivy-config alerts, all intentional or accepted (W3/W5, E1, a test Dockerfile) | yes | PASS |
| D6 | **Image scanning before deployment** | Trivy `--exit-code 1` HIGH/CRITICAL before push; Inspector on ECR after | Job order; Inspector coverage of the image manifest `ACTIVE/SUCCESSFUL` | yes | PASS |
| D7 | Optional simulated attack | boundary denials, SA-token abuse, anonymous download | Evidence `security/evidence/aws-validation-2026-11-28.txt` (previous deployment, same code). Not re-run today | — | OPTIONAL |

### Cloud-native security

| ID | Requirement | Implementation | Validation | Result | Status |
|---|---|---|---|---|---|
| C1 | **Control-plane audit logging** | CloudTrail `wiz-exercise-trail`; EKS api/audit/authenticator logs | `IsLogging=true`, multi-region, log validation, KMS, CWL delivery 18:10 UTC; data events on the backup bucket; EKS log group has 12 streams; flow logs ACTIVE | on | PASS |
| C2 | ≥1 **preventative** control | permissions boundary on the VM role; EBS default encryption; PSA baseline; S3 TLS-only; ECR immutable tags | Boundary attached; IAM simulation with boundary: c5.4xlarge, no-IMDSv2, eu-west-1, `iam:CreateUser` → **explicitDeny**; EBS default encryption `True`; plain-HTTP S3 → 403 | works | PASS |
| C3 | ≥1 **detective** control | Config (10 rules), GuardDuty, Inspector, Security Hub, alarms | Config NON_COMPLIANT: `restricted-ssh`, `s3-bucket-public-read-prohibited`, `iam-policy-no-statements-with-full-access`, `ec2-instance-no-public-ip`, `eks-endpoint-no-public-access`; GuardDuty `Policy:S3/BucketAnonymousAccessGranted` (8.0) today; Inspector VM **306 C / 1,791 H / 1,278 M**; Security Hub S3.2 CRITICAL, S3.8/EC2.18/EC2.9/EKS.1 HIGH | real findings | PASS |
| C4 | **Demonstrate** the tools and their impact | `docs/demo-guide.md` | Findings available live, **but**: `UnauthorizedAPICalls` alarm is permanently in ALARM from self-inflicted KMS denials (G2); attack-simulation evidence is from the previous deployment; `s3-bucket-level-public-access-prohibited` still `INSUFFICIENT_DATA` | demo weakened | **PARTIAL** (G2, G3) |
| C5 | Optional: security in CI/CD | Checkov, Trivy, govulncheck, CodeQL, gitleaks, SBOM | runs green | — | OPTIONAL |

### TLS enhancement

| ID | Check | Validation | Status |
|---|---|---|---|
| T1 | Subdomain resolves | `dig NS` → 4 Route 53 servers; `dig A` → ALB IPs | PASS |
| T2 | Certificate valid | `ISSUED`, `AMAZON_ISSUED`, CN/SAN `lab.todo.college`, chain verified (`ssl_verify_result=0`), until 2027-06-17 | PASS |
| T3 | Attached to the right load balancer | ACM `InUseBy` = `loadbalancer/app/k8s-tasky-tasky-435641182a/…`; 443 listener uses it | PASS |
| T4 | HTTPS works | `https://lab.todo.college/` → 200; full app flow over HTTPS | PASS |
| T5 | HTTP → HTTPS | port 80 default action `redirect HTTP_301` → `https://lab.todo.college:443/` | PASS |
| T6 | Renewal configured | `RenewalEligibility=ELIGIBLE`, DNS validation record in the Route 53 zone (managed renewal) | PASS |
| T7 | Doesn't change mandatory items | W3, W5, W6 still present today; HTTP-only path kept when `APP_DOMAIN` is unset | PASS |

---

## 4. AWS infrastructure validation (evidence)

```
EKS wiz-exercise-eks: ACTIVE, 1.36, endpoint public+private (0.0.0.0/0), auth mode API,
  logging [api,audit,authenticator], secrets encrypted with KMS
Cluster subnets:  subnet-…6337 10.0.12.0/23 MapPublicIp=False default→nat-0a24…
                  subnet-…3b06 10.0.10.0/23 MapPublicIp=False default→nat-0a24…
Node group: ACTIVE, t3.medium, AL2023, min2/max3/desired2, no health issues
MongoDB VM i-088c057afc4da89ea: t3.small, public subnet, private 10.0.0.252, IMDSv2 required
  AMI ubuntu/images/hvm-ssd/ubuntu-focal-20.04-amd64-server-20250624
MongoDB SG: 22 ← 0.0.0.0/0 ; 27017 ← sg-0780e57718a296a78 (EKS cluster SG)
VM role: AmazonSSMManagedInstanceCore + wiz-exercise-mongodb-intentionally-overpermissive
  boundary arn:aws:iam::<acct>:policy/wiz-exercise-workload-boundary
Internet → VM: 22/tcp OPEN, 27017/tcp not reachable
```

## 5. Application functionality validation (evidence)

```
signup        {"InsertedID":"6b0f0d5c…"} HTTP 200
login         {"msg":"login successful"} HTTP 200, cookie "token" set
wrong pw      HTTP 500   (upstream quirk: login is refused, but the status should be 401)
create ×2     {"insertedId":…} HTTP 200 ×2
list          [{"ID":…,"name":"audit todo one",…},{…"audit todo two"…}]
in MongoDB    user doc {email, password:"$2a$14$<bcrypt-hash>"} ; todos {"audit todo one"},{"audit todo two"}
delete one    DELETE /todo/<user>/<id> → 200 ; list shows only the other todo
clear all     DELETE /todos/<user> → 200 ; list → null
no cookie     GET /todos/<user> → 401
```

## 6. Kubernetes validation (evidence)

```
nodes: ip-10-0-11-194, ip-10-0-13-60  Ready  v1.36.5  INTERNAL-IP 10.0.x  EXTERNAL-IP <none>
deployment tasky 2/2, pods Running (both on ip-10-0-11-194: soft spread rule), service ClusterIP 80→8080
endpoints 10.0.10.101:8080, 10.0.10.85:8080 ; ALB targets healthy ×2
image <acct>.dkr.ecr.us-east-1.amazonaws.com/tasky:4023c5d7… (ECR: IMMUTABLE, scanOnPush, KMS)
env MONGODB_URI <- secret tasky-secrets/MONGODB_URI ; SECRET_KEY <- secret tasky-secrets/SECRET_KEY
/app/wizexercise.txt: Name: Raja / Git commit: 4023c5d7… / Image build date (UTC): 2026-12-01T17:41:13Z
clusterrolebinding tasky-cluster-admin: cluster-admin -> ServiceAccount/tasky/tasky ; can-i * * : yes
namespace tasky PSA: enforce=baseline, warn/audit=restricted
aws-load-balancer-controller v3.7.0 2/2 ; ingressclass alb
```

## 7. MongoDB and backup validation (evidence)

```
Ubuntu 20.04.6 LTS ; kernel 5.15.0-1084-aws ; db version v4.4.29 ; OpenSSH_8.2p1
held: mongodb-org mongodb-org-database-tools-extra mongodb-org-mongos mongodb-org-server mongodb-org-shell mongodb-org-tools
mongod.conf: net port 27017 ; security authorization: enabled ; mongod active
unauthenticated query → "command aggregate requires authentication"
timer: NEXT Wed 2026-12-02 02:02:54 UTC, LAST n/a ; OnCalendar=*-*-* 02:00:00 UTC ; Persistent=true ; RandomizedDelaySec=300
journal: 15:16:08 uploaded s3://wiz-exercise-mongo-backups-<acct>/backups/mongodb-20261201T151606Z.archive.gz (1354 bytes)
bucket policy: IntentionalWeaknessPublicRead (s3:GetObject *), IntentionalWeaknessPublicList (s3:ListBucket *), DenyInsecureTransport
bucket BPA: BlockPublicPolicy=false, RestrictPublicBuckets=false ; account BPA: none
anonymous list HTTP 200 (1 key) ; anonymous get HTTP 200 (1354 bytes, gzip ok) ; plain HTTP 403
IMDS: role wiz-exercise-mongodb-role ; IMDSv1 request → 401
```

## 8. DevSecOps validation (evidence)

```
repo: public, secret_scanning enabled, push_protection enabled, dependabot_security_updates enabled
main protection: checks [fmt/validate/IaC scan, go vet/test/govulncheck, docker build/image scan/manifest scan, gitleaks, codeql],
  strict, 1 review, linear, no force push, enforce_admins=false
environments: infra-production [required_reviewers, protected branches only] ; app-production [protected branches only]
Actions: default token read-only, cannot approve PRs ; repo secrets: 0 ; all actions pinned to commit SHAs
OIDC trust (immutable subject repo:raja-test96@235037324/technical-exercise@1475413624):
  infra-plan  → :pull_request, :ref:refs/heads/main
  infra-apply → :environment:infra-production
  app-deploy  → :environment:app-production
runs on main: infra 46704445536 success ; app 46705398837 success ; security 46708663891 success
open code-scanning alerts: CodeQL 22 (A2 cookies, triaged sql-injection FPs, …), Trivy 9 (all intentional/accepted IaC)
```

## 9. Cloud-native security validation (evidence)

```
CloudTrail: multiRegion, validation, KMS, CWL ; IsLogging=true ; selectors: management + backup-bucket object events
Preventative (IAM simulation with the boundary, resource instance/*):
  c5.4xlarge → explicitDeny ; t3.micro without IMDSv2 → explicitDeny ; eu-west-1 → explicitDeny ; iam:CreateUser → explicitDeny
  t3.micro + IMDSv2 + us-east-1 → allowed (W4 stays real)
Config recorder recording=True ; NON_COMPLIANT: ec2-instance-no-public-ip, eks-endpoint-no-public-access,
  iam-policy-no-statements-with-admin-access, iam-policy-no-statements-with-full-access, restricted-ssh, s3-bucket-public-read-prohibited
  COMPLIANT: cloudtrail-enabled, ec2-imdsv2-check, eks-secrets-encrypted ; INSUFFICIENT_DATA: s3-bucket-level-public-access-prohibited
GuardDuty ENABLED (incl. EKS_AUDIT_LOGS, S3_DATA_EVENTS): Policy:S3/BucketAnonymousAccessGranted 8.0 ; Policy:IAMUser/RootCredentialUsage 2.0
Inspector EC2+ECR ENABLED: VM 306 C / 1791 H / 1278 M ; each EKS node 2 C / 17 H / 8 M ; image manifest scanned (index = UNSUPPORTED_MEDIA_TYPE)
Security Hub FSBP: S3.2 FAILED CRITICAL ; S3.8, EC2.18, EC2.9, EKS.1 FAILED HIGH
Alarms: UnauthorizedAPICalls ALARM (self-inflicted, see G2) ; AuditTamperAttempts, S3PolicyOrPABChanges, SecurityGroupChanges OK
```

## 10. TLS implementation validation

See T1–T7 above. Raw output: `security/evidence/tls-validation-2026-12-01.txt`.
Listener 443 `ELBSecurityPolicy-TLS13-1-2-2021-06`. TLS 1.3 by default, TLS 1.2 accepted, TLS 1.1 refused by the ALB.

## 11. Documentation completeness assessment

| Document | Covers | Accuracy issues found | Status |
|---|---|---|---|
| End-to-end technical doc | all 14 requested topics | none found | PASS |
| Technology selection doc | every service, alternatives, pros/cons, cost | says Inspector didn't cover nodes ("without SSM"); **Inspector now covers both nodes** | PARTIAL |
| README.md | overview, layout, quick start, proof commands, TLS | none found | PASS |
| Architecture diagrams (`docs/architecture.md`) | architecture | **no HTTPS/Route 53/ACM** | PARTIAL |
| Terraform deployment guide (`docs/deployment-guide.md`) | bootstrap, infra, app, teardown | **no `APP_DOMAIN`/TLS steps** (they're in README and `tls.md`) | PARTIAL |
| Kubernetes deployment guide | deployment-guide §3 + end-to-end §6 | none found | PASS |
| Security findings + remediation | W1–W6, E1–E3, A1–A5 | cites **previous deployment** IDs (`i-0225a7…`) and counts; claims Inspector doesn't cover nodes | PARTIAL |
| CI/CD documentation | end-to-end §10, workflow headers | none found | PASS |
| Troubleshooting guide | 12 issues + runbook | missing the later real issues: Inspector teardown timeout, preflight zone lookup bug, KMS AccessDenied noise | PARTIAL |
| Demo guide | demo steps | no HTTPS step; nothing on the alarm caveat | PARTIAL |
| Cleanup / teardown | deployment-guide §4, `teardown.sh` | none found | PASS |
| Requirements checklist | 27 items | dated 2026-11-28; V6 note refers to the old schedule | PARTIAL |
| Presentation deck (16 slides) | full story | **no TLS slide**; slide 15 lists "HTTPS + WAF" as future work; built without "the provided template" | PARTIAL |
| Interview Q&A (30) | Q&A | old resource IDs; no TLS or portability questions | PARTIAL |

---

## 12. Missing requirements and identified gaps (prioritised)

| # | Gap | Why it matters | Minimum fix | Needs approval? |
|---|---|---|---|---|
| **G1** | Daily backup schedule never observed; the only backup predates the app data | The brief says "automatically backed up **on a daily basis**". The panel will open the public bucket and expect to see *data* in the dump | (a) **No cost:** keep the environment up past 2026-12-02 02:05 UTC, then verify `LAST` and the new S3 object. Or (b) **now:** `sudo systemctl start mongo-backup.service` on the VM (one S3 object, ~1 KB) to prove the systemd path and a dump with data; the nightly run still needs (a) | (b) yes, it writes to the environment |
| **G2** | `UnauthorizedAPICalls` alarm permanently in ALARM: `kms:GenerateDataKey` AccessDenied for `wiz-exercise-vpc-flow-logs`, `wiz-exercise-cloudtrail-to-cwl` and `AWSServiceRoleForAmazonEKS` about every 5 minutes. Logs still arrive | A detective control that's always red has no signal. If the panel asks "what triggered this alarm?", the honest answer today is "our own misconfiguration" | Add KMS key-policy statements allowing those principals `kms:GenerateDataKey*`/`Decrypt` scoped with `kms:ViaService = logs.us-east-1.amazonaws.com` (`modules/security/kms.tf`). One Terraform apply, no new billable resources. Then confirm the alarm returns to OK | **yes**, infra change |
| G3 | Attack simulations not re-run on the current deployment | Evidence for "demonstrate impact" comes from the 11-28 deployment | Re-run the safe simulations from `demo-guide.md`: denied API calls from the VM, SA-token reads, anonymous download. They generate findings and alarms, not changes | yes (it acts on the account) |
| G4 | Which AWS account the demo should run from | The panel may expect a specific account | Ask the recruiter | your decision |
| G5 | "Provided template" for the presentation not used | The brief says "leveraging the provided template" | Ask the recruiter for it. If none exists, say so up front. Add a TLS slide and update slide 15 | — |
| G6 | Stale documents (see §11) | Panel members may read the repo; wrong IDs or claims hurt credibility | Docs-only PR: refresh IDs/counts, Inspector node coverage, TLS in architecture, deployment guide, demo guide, deck and Q&A; add 3 troubleshooting entries | no |
| G7 | Root user signed in to the console now (GuardDuty `RootCredentialUsage`; root MFA controls NON_COMPLIANT in Security Hub) | Real account-hygiene risk, and visible in your own findings if you show GuardDuty | Sign out of root, use the IAM user, enable MFA on root and on `test-user` | your action |
| G8 | Both app pods on one node | Spread rule is `ScheduleAnyway`; a node loss drops the app briefly | Optional: `whenUnsatisfiable: DoNotSchedule`, or a PodDisruptionBudget | optional |
| G9 | PRs merged with `--admin` (review bypass, `enforce_admins=false`) | A panel may ask "who reviews your changes?" | Explain it (single maintainer, required checks still run). Optional: a second reviewer account or a CODEOWNERS file | no |
| G10 | ECR images pushed as an OCI index (buildx provenance) → Inspector marks the index `UNSUPPORTED_MEDIA_TYPE` and scans the child manifest; ECR basic scan status is empty | Minor confusion when showing ECR scan results | Optional: `docker build --provenance=false` in `app.yml` | no (code change) |
| G11 | Wrong password returns HTTP 500 | Upstream behaviour; login is still refused | Mention as known (with A1/A2); no change needed | no |

### Resolution log (after the audit)

The tables above record the audit **as found** on 2026-12-01. Fixes approved afterwards:

| Gap | Action | Result | Status now |
|---|---|---|---|
| G1 | 2026-12-01 18:23 UTC: `systemctl start mongo-backup.service` on the VM (the same unit the timer triggers) | `Result=success`; `mongodb-20261201T182338Z.archive.gz` (2,084 bytes) uploaded; anonymous list + download of it work; the dump contains 5 user e-mails and their bcrypt hashes. **Scheduled run:** timer LAST `Wed 2026-12-02 02:05:14 UTC`; journal `uploaded …/backups/mongodb-20261202T020514Z.archive.gz (2219 bytes)`; an anonymous listing shows all 3 backups; NEXT 2026-12-03 02:02:30 UTC | ✅ resolved 2026-12-02 ([evidence](../security/evidence/g1-g2-verification-2026-12-02.txt)) |
| G2 | PR #10: KMS key-policy statement `LogDeliveryRoles` (`kms:GenerateDataKey*` for the flow-logs, CloudTrail→CWL and EKS service-linked roles, matched by `aws:PrincipalArn`). Applied 2026-12-01 18:44 UTC: `0 added, 1 changed` (only the key policy) | `UnauthorizedAPICalls` back to **OK at 18:58:10 UTC** and still OK on 2026-12-02 04:17 UTC; **0** KMS AccessDenied and **0** AccessDenied/Unauthorized events of any kind since the apply; W4 policy unchanged | ✅ resolved 2026-12-01 ([evidence](../security/evidence/g1-g2-verification-2026-12-02.txt)) |
| G6 | Docs PR: security-findings (current IDs and counts, Inspector node coverage, root usage), interview-qa (IDs + 3 new questions), technology-selection, end-to-end (current counts), architecture (HTTPS), deployment guide (`APP_DOMAIN` step), demo guide (HTTPS, dump impact, pre-flight checks), troubleshooting (#13–#15), requirements checklist (refreshed, honest ⏳ for V6/C4/P1, enhancements table), deck (17 slides: HTTPS slide, alarm lesson, slide 2 and 15 updated; validated and visually checked) | done | ✅ |
| G3 | 2026-12-02 08:08–08:10 UTC: anonymous backup read (W5); SA-token reads of kube-system and `tasky` secrets (W6); from the VM, dry-run t3.micro plus c5.4xlarge, non-IMDSv2, `create-user` and `stop-logging` (W4) | W5: 8 bcrypt hashes readable without credentials. W6: 5 EKS audit entries for `system:serviceaccount:tasky:tasky` (`list secrets` → 200). W4: t3.micro would succeed, the rest hit the boundary's explicit deny or AccessDenied; CloudTrail has StopLogging + CreateUser AccessDenied; `AuditTamperAttempts` → ALARM 08:11:41. Note: `UnauthorizedAPICalls` also fires on console browsing (Billing, Organizations, Resource Explorer AccessDenied), and EC2 dry-run denials aren't delivered to CloudTrail | ✅ resolved 2026-12-02 ([evidence](../security/evidence/g3-attack-simulation-2026-12-02.txt)) |
| G4 | Asked the recruiter which AWS account to demo from | The personal AWS account is fine | ✅ resolved 2026-12-02 |
| G5 | Asked the recruiter for the presentation template | Template supplied (Wiz Support Technical Exercise v3.0); an 8-slide deck was built on it and kept outside this public repo | ✅ resolved 2026-12-02 |
| G7 | Root sign-out + MFA | your action | open |

## 13. Recommended fixes (order)

1. **Today, no approval needed:** G7 (root sign-out and MFA), G5 (ask the recruiter about the template).
2. **With your approval:** G2 (KMS key policy, one apply), then G1(b) (manual backup run), then G3 (re-run the simulations and save the evidence).
3. **Tonight, no cost:** keep the environment up past 02:05 UTC, then verify the scheduled backup (G1a).
4. **Docs-only PR:** G6 plus an updated requirements checklist, then regenerate the deck with a TLS slide.

## 14. Actual validation evidence and command outputs

The raw outputs of the four audit scripts are summarised in §4–§9 (account ID masked; no secrets printed;
passwords were read on the VM itself and never left it). Earlier dated evidence:
`security/evidence/aws-validation-2026-11-28.txt` and `security/evidence/tls-validation-2026-12-01.txt`.

## 15. Final readiness assessment

**Technical build: strong.** 42 of 53 checks pass live. No requirement fails. The two PARTIAL technical items
(G1, G2) are fixable in under an hour.

**Completed components:**
- the two-tier app over HTTPS
- EKS in private subnets
- the MongoDB VM with all four VM weaknesses
- the public backups
- cluster-admin
- the Ingress/ALB
- the IaC and app pipelines with gates, approvals and OIDC
- CloudTrail, EKS audit logs and flow logs
- the permissions boundary and other preventative controls
- Config, GuardDuty, Inspector, Security Hub and alarms
- portability scripts
- HTTPS on `lab.todo.college`
- two in-depth technical documents

**Outstanding:** G7 (hygiene).
G1–G6 are resolved (see the resolution log in §12).

### Commands to demonstrate

```bash
# context
aws sts get-caller-identity ; aws eks update-kubeconfig --region us-east-1 --name wiz-exercise-eks
kubectl get nodes -o wide                                   # private IPs only
kubectl -n tasky get deploy,pods,svc,ingress -o wide
# wizexercise.txt
kubectl -n tasky exec deploy/tasky -- cat /app/wizexercise.txt
grep -n wizexercise application/tasky/Dockerfile             # how it got in
# env var + DB
kubectl -n tasky get deploy tasky -o jsonpath='{.spec.template.spec.containers[0].env}'
# cluster-admin
kubectl get clusterrolebinding tasky-cluster-admin -o wide
kubectl auth can-i '*' '*' --as=system:serviceaccount:tasky:tasky
# app + data in DB: use https://lab.todo.college, add a todo, then on the VM:
ssh -i ~/.ssh/wiz-exercise-mongo ubuntu@<vm-ip>             # SSH open to the world [W3]
lsb_release -d ; mongod --version | head -1                  # [W1][W2]
mongo -u admin -p --authenticationDatabase admin go-mongodb --eval 'db.todos.find().pretty()'
systemctl list-timers mongo-backup.timer                     # daily schedule
# public bucket
curl -s "https://wiz-exercise-mongo-backups-<acct>.s3.amazonaws.com/?list-type=2" | xmllint --format - | head
# over-permissive role + boundary (from the VM)
aws sts get-caller-identity ; aws ec2 describe-instances --region us-east-1 --query 'length(Reservations)'
aws ec2 run-instances --instance-type c5.4xlarge …          # → explicit deny in a permissions boundary
# TLS
curl -sI http://lab.todo.college | head -3 ; curl -s -o /dev/null -w '%{http_code}\n' https://lab.todo.college
```

### Architecture decisions to be able to explain

EKS vs ECS; why MongoDB is on EC2 (set by the brief) and the production alternative; ALB via the LB Controller and
`target-type: ip`; one NAT gateway; SG-to-SG reference for 27017; the permissions boundary vs removing W4; OIDC and
the immutable subject; access entries and Pod Identity; Checkov + Trivy (two scanners, and why); Config vs Security Hub;
the public EKS endpoint (E1); ACM + Route 53 subdomain delegation; and the native-tool gaps a CNAPP fills. Details are in
`docs/aws-resources-and-technology-selection.md`.

### Likely panel questions (from this implementation)

1. Walk through the path from the internet to the database contents. Which single fix breaks the most paths?
2. The VM role has `ec2:*`. What exactly stops crypto-mining, and what *doesn't* it stop? (Snapshot exfiltration and `PassRole` to the node role are still possible.)
3. Why is the EKS API endpoint public, and how would you remove that?
4. How do you know the image in the cluster is the one you scanned? (Immutable SHA tags, the artifact hand-off, the commit inside `wizexercise.txt`.)
5. Your alarm is red. What triggered it? (Answer G2 first.)
6. Inspector found nothing on MongoDB 4.4. Why, and how would you catch it?
7. GuardDuty didn't flag the cluster-admin token use. What would? (Audit-log queries, a CNAPP, Kubernetes runtime detection.)
8. How is MongoDB "restricted to Kubernetes" if `bindIp` is `0.0.0.0`? (SG on the cluster SG; a NetworkPolicy/SG-for-pods would tighten it.)
9. How do secrets flow, and who can read them? (Secrets Manager → K8s Secret; anyone with cluster-admin, i.e. W6.)
10. How would Wiz correlate these findings into one attack path?

### Areas the panel may challenge

- the public EKS endpoint (E1)
- a single NAT gateway
- the app Secret readable through W6
- PR reviews bypassed with `--admin`
- the alarm noise (G2)
- the backup schedule not yet observed (G1)
- TLS ending at the ALB, so traffic inside the VPC is plain HTTP
- no NetworkPolicies
- no WAF/HSTS

### Suggested improvements (security)

- private EKS endpoint with self-hosted runners
- NetworkPolicies, or security groups per pod
- a least-privilege app SA with `automountServiceAccountToken: false`
- DocumentDB/Atlas, or a patched VM reached through SSM with no SSH
- a private bucket with Object Lock and KMS
- SCPs in an Organization
- WAF and HSTS on the ALB
- Kyverno/OPA admission policies
- image signing (cosign) with admission verification
- GuardDuty runtime monitoring for EKS
- the KMS fix for G2

### 45-minute demo checklist

| Min | Segment | Show |
|---|---|---|
| 0–3 | Intro, scope, what's required vs added | Slide 1–2 |
| 3–8 | Architecture and request flow | Diagram; `https://lab.todo.college` |
| 8–14 | App + data in DB | Add a todo → SSH → `db.todos.find()` |
| 14–20 | Kubernetes requirements | nodes (private IPs), env var, `wizexercise.txt` (Dockerfile + `kubectl exec`), cluster-admin `can-i` |
| 20–25 | VM weaknesses | `lsb_release`, `mongod --version`, SSH from the internet, IMDS role, timer, public bucket `curl` |
| 25–31 | Pipelines + repo controls | a run: Checkov/Trivy gates, approval, OIDC roles; branch protection; Security tab |
| 31–38 | Cloud controls + impact | CloudTrail event of a boundary deny; Config NON_COMPLIANT; GuardDuty S3 finding; Inspector 306 critical; Security Hub; EKS audit log of the SA token use |
| 38–41 | Toxic combination / attack path; native-tool gaps → CNAPP value | threat-model slide |
| 41–43 | HTTPS (E2 fixed) | `curl -I http://…` → 301; certificate |
| 43–45 | Challenges and lessons (12+ real issues), what I'd do next | troubleshooting slide |

**Before the call:**
- the environment has been up more than 24 hours (G1)
- the alarm is OK (G2)
- `aws sts get-caller-identity` shows `test-user`
- kubeconfig works
- the SSH key loads
- the browser has `https://lab.todo.college` open
- the GuardDuty, Config and Security Hub consoles are open in tabs
- the root console session is signed out
