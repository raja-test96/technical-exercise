# AWS resources, services and technology selection: architecture decision document

Why each service, tool and technology in this project was chosen, what else could have been used, and the
trade-offs. Companion document (how it all works): [end-to-end-application-technical-documentation.md](end-to-end-application-technical-documentation.md).

**Labels:** **[REQ]** required by the exercise · **[Wn]** intentional weakness · **[BONUS]** added on top.
Some choices were **fixed by the exercise** (e.g. MongoDB on a VM, an outdated OS, a public bucket). Those are
marked *"set by the brief"* and the reasoning explains what the exercise is testing.

Cost figures are approximate **us-east-1 list prices** at the time of writing. They're for scale, not a quote.
The whole running lab costs about **$8/day**, mostly the EKS control plane, the NAT gateway, two nodes and the ALB.

---

## Contents
- [Decision summary](#decision-summary)
- [Key comparisons](#key-comparisons)
- [Service-by-service records](#service-by-service-records)
  - Compute and containers: EKS · managed node group · EC2 (MongoDB VM) · ECR · AWS Load Balancer Controller · ALB
  - Data: MongoDB 4.4 · S3 (backups) · Secrets Manager · KMS
  - Network: VPC · NAT gateway · S3 gateway endpoint · security groups
  - Identity: IAM + permissions boundary · GitHub OIDC · EKS access entries · EKS Pod Identity
  - Security and audit: CloudTrail · EKS control-plane logs · VPC flow logs · Config · GuardDuty · Inspector · Security Hub · CloudWatch alarms + SNS
  - Delivery: Terraform · GitHub Actions · Docker multi-stage · Checkov · Trivy · govulncheck · CodeQL · gitleaks · Dependabot
  - Bonus: Route 53 · ACM
- [What I would change for production](#what-i-would-change-for-production)

---

## Decision summary

| Area | Selected | Main alternatives | One-line reason |
|---|---|---|---|
| Container orchestration | **Amazon EKS** (managed node group) | ECS on Fargate/EC2, self-managed K8s (kOps/kubeadm) | Brief asks for Kubernetes; EKS runs the control plane for us and plugs into IAM, VPC and ALB |
| Database | **MongoDB 4.4.29 on EC2** | DocumentDB, MongoDB Atlas, MongoDB in-cluster | *Set by the brief*: a VM with an outdated OS and DB is the point of the exercise |
| Backups | **S3** | EBS snapshots, AWS Backup | Object storage is what the brief asks for; cheap, durable, policy-controlled (made public on purpose) |
| Load balancer | **ALB** via the AWS Load Balancer Controller | NLB, classic ELB, NGINX ingress behind an NLB | HTTP app: L7 routing, health checks, ACM TLS, redirect, created from a K8s Ingress |
| IaC | **Terraform** | CloudFormation, CDK, Pulumi | Multi-provider, readable plan, large ecosystem, works with every scanner |
| CI/CD | **GitHub Actions** | AWS CodePipeline/CodeBuild, Jenkins, GitLab CI | Code is in GitHub; OIDC to AWS, environments with approvals, native SARIF upload |
| Image scan | **Trivy** (+ Inspector on ECR) | Grype, Snyk, ECR basic scanning, Docker Scout | Free, fast, one tool for images + IaC + SBOM, pinned by digest |
| IaC scan | **Checkov** (+ Trivy config) | tfsec (now in Trivy), KICS, Terrascan | Deep Terraform + K8s policies, inline justified skips |
| Posture | **AWS Config** rules **and** Security Hub | either alone, third-party CSPM (Wiz) | Config evaluates resources; Security Hub aggregates and scores. They're complementary |
| Threats | **GuardDuty** | third-party CDR | Agentless, analyses CloudTrail/DNS/flow/EKS audit logs |
| CVEs | **Inspector v2** | agent-based scanners | Agentless for ECR, SSM-based for EC2, results flow into Security Hub |
| Secrets | **Secrets Manager** | SSM Parameter Store, K8s Secrets only, Vault | Encrypted, IAM-scoped, readable by both the VM and the pipeline |
| Pipeline auth | **GitHub OIDC** | IAM user access keys in GitHub secrets | No long-lived keys; trust scoped to repo + environment |
| K8s auth | **EKS access entries** | `aws-auth` ConfigMap | API-managed, auditable, no YAML lockout risk |
| Pod → AWS auth | **EKS Pod Identity** | IRSA, node role | No OIDC provider per cluster; simplest current mechanism |
| **[BONUS]** DNS | **Route 53** subdomain zone | keep DNS at GoDaddy | ALB alias at any name, automated ACM validation, API for the pipeline |
| **[BONUS]** TLS | **ACM** | Let's Encrypt + cert-manager, bought certificate | Free, auto-renewing, attaches directly to the ALB, the private key never leaves AWS |

---

## Key comparisons

### Amazon EKS vs ECS vs self-managed Kubernetes

| | **EKS (selected)** | ECS (Fargate or EC2) | Self-managed (kOps, kubeadm on EC2) |
|---|---|---|---|
| Meets "Kubernetes" requirement | ✅ | ❌ (not Kubernetes) | ✅ |
| Control plane | AWS-managed, multi-AZ, patched | none to manage | **you** run etcd, API server, upgrades, backups |
| Kubernetes features (RBAC, Ingress, `kubectl`) | full | ECS concepts instead | full |
| IAM integration | access entries, Pod Identity | task roles (simplest) | DIY (IRSA via a self-hosted OIDC issuer) |
| Audit logs | API/audit/authenticator → CloudWatch | CloudTrail only | DIY |
| Cost | **$0.10/h control plane** (~$73/month) + nodes | no control-plane fee | EC2 for masters + much more ops time |
| Fit for this exercise | **Best**: the brief needs K8s RBAC (cluster-admin W6), Ingress, `kubectl` demo | Fails the brief | Too much undifferentiated work; more failure modes on demo day |

**Why EKS:** the exercise tests Kubernetes security (a cluster-admin binding, a mounted token, an Ingress).
EKS gives real Kubernetes without running the control plane, and its audit logs are what caught the W6 token abuse.
**Downside:** the control-plane fee, and slower create/destroy (about 10–15 minutes).

### EC2-hosted MongoDB vs managed database (DocumentDB / Atlas)

| | **MongoDB on EC2 (selected, set by the brief)** | Amazon DocumentDB | MongoDB Atlas |
|---|---|---|---|
| Brief: "VM, outdated OS, outdated DB, SSH, over-permissive role" | ✅ only option | ❌ no OS, no SSH, can't pin an old engine | ❌ same |
| Patching, backups, HA | **you** | AWS | MongoDB Inc. |
| Compatibility | real MongoDB | MongoDB-*compatible* API (not every feature) | real MongoDB |
| Cost | t3.small ~$0.02/h | from ~$0.08/h per instance + storage/IO | free tier, then per cluster |
| Security posture | everything is your job (that's the lesson) | private VPC, TLS, IAM auth, managed patching | network isolation, encryption, managed patching |

**Why EC2:** the exercise deliberately needs a host you're responsible for, so it can show how an EOL OS, an EOL DB,
public SSH and an over-broad instance role combine. **In production** I'd use DocumentDB or Atlas in private subnets,
with TLS and automatic patching. See [security/remediation.md](../security/remediation.md).

### MongoDB vs Amazon DocumentDB

Tasky uses the official Go MongoDB driver and standard CRUD. It would run on DocumentDB with a TLS-enabled
connection string. DocumentDB is *API-compatible*, not MongoDB itself: some operators, index types and
versions differ. For this exercise MongoDB is required, and its EOL version (4.4) is part of the finding (W2).

### S3 vs EBS (snapshots) for database backups

| | **S3 object (selected)** | EBS snapshot | AWS Backup |
|---|---|---|---|
| What's stored | a portable `mongodump` archive (logical) | a block-level image of the whole volume | snapshots plus policies |
| Restore | `mongorestore` anywhere, any version-compatible server | new volume → attach to an instance | via the service |
| Exercise fit | ✅ "object storage, publicly readable and listable" | ❌ not object storage; can be shared but not "public listing" | ❌ |
| Cost | ~$0.023/GB-month, lifecycle expiry after 30 days | ~$0.05/GB-month (incremental) | plus service fees |
| Consistency | consistent dump while the DB runs | crash-consistent unless you freeze I/O | depends |

**Why S3:** the brief requires object storage with public read and list (W5). Logical dumps are small and portable,
and the bucket shows the classic "public backup" breach. **In production:** keep it private, use Object Lock or
versioning, KMS, and cross-account copies.

### ALB vs NLB

| | **ALB (selected)** | NLB |
|---|---|---|
| Layer | 7 (HTTP/HTTPS) | 4 (TCP/UDP/TLS) |
| HTTP → HTTPS redirect, host/path rules | ✅ | ❌ |
| ACM TLS termination | ✅ | ✅ (TLS listener) |
| Health checks | HTTP path (`/`) | TCP/HTTP |
| From a Kubernetes **Ingress** | ✅ AWS LB Controller | via a `Service` of type LoadBalancer |
| WAF integration | ✅ | ❌ |
| Static IPs | ❌ (DNS name) | ✅ (EIP per AZ) |
| Cost | ~$0.0225/h + LCUs | ~$0.0225/h + NLCUs |

**Why ALB:** Tasky is an HTTP app. The brief asks for an Ingress, and the bonus needs HTTP→HTTPS redirect and ACM.
NLB would only make sense for non-HTTP traffic or fixed IPs.

### Terraform vs AWS CloudFormation

| | **Terraform (selected)** | CloudFormation / CDK |
|---|---|---|
| Scope | AWS + anything else (GitHub, DNS, Helm) | AWS only (CDK adds code, still CFN underneath) |
| Plan / preview | `terraform plan`, easy to read, posted in the pipeline summary | change sets |
| State | you manage it (S3 + native lock) | AWS manages it |
| Drift detection | `plan` shows it | drift detection feature |
| Scanners | Checkov, Trivy, tfsec, KICS all understand HCL | supported, smaller ecosystem |
| Language | HCL, declarative | YAML/JSON (CDK: TypeScript/Python) |
| Cost | free (CLI) | free |

**Why Terraform:** it's the industry default for multi-cloud teams (and Wiz customers). The plan output is easy to
review in a PR, and every IaC scanner supports it. **Downside:** you have to protect the state file, which here
is a private, versioned, encrypted, TLS-only bucket with `prevent_destroy`.

### GitHub Actions vs AWS CodePipeline

| | **GitHub Actions (selected)** | CodePipeline + CodeBuild |
|---|---|---|
| Where the code lives | same place | needs a connection to GitHub |
| AWS auth | **OIDC**, short-lived, trust per repo and environment | IAM service role (native) |
| Approvals | environments with required reviewers, branch policies | manual approval action |
| Security integrations | SARIF → code scanning, Dependabot, secret scanning, CodeQL | via CodeBuild scripts |
| Marketplace | large (pinned to SHAs here) | fewer ready-made actions |
| Cost | free for public repos | per pipeline + build minutes |

**Why GitHub Actions:** the repo is on GitHub. PR checks, branch protection, environments, code scanning and the
pipeline live in one place, and OIDC removes stored AWS keys. **Downside:** third-party actions are a supply-chain
risk. That's handled by pinning every action to a commit SHA and every scanner image to a digest.

### Trivy vs other container scanners

| | **Trivy (selected)** | Grype | Snyk Container | ECR basic / Inspector |
|---|---|---|---|---|
| Image CVEs | ✅ | ✅ | ✅ | ✅ |
| IaC misconfig + SBOM in the same tool | ✅ | ❌ (SBOM via Syft) | partly | ❌ |
| Runs offline in CI, no account | ✅ | ✅ | needs an account | AWS-side, after push |
| Blocks *before* push | ✅ | ✅ | ✅ | ❌ (scans after push) |
| Cost | free | free | paid tiers | Inspector per image |

**Why Trivy:** one free, fast binary for the image gate (`--ignore-unfixed`, HIGH/CRITICAL), IaC config and a
CycloneDX SBOM, so a vulnerable image never reaches ECR. **Inspector** stays on as a second, registry-side
opinion that keeps re-scanning images when new CVEs appear.

### AWS Config vs Security Hub

They aren't alternatives; they do different jobs:

| | **AWS Config** | **Security Hub** |
|---|---|---|
| What it is | configuration recorder + rule engine | findings aggregator + security standards |
| Answers | "is *this resource* compliant with *this rule*, and how did it change?" | "what's my overall posture across services?" |
| Here | 10 managed rules, e.g. `restricted-ssh`, `s3-bucket-public-read-prohibited`, `iam-policy-no-statements-with-full-access` | AWS Foundational Security Best Practices; collects GuardDuty, Inspector and Config results |
| Depends on | itself | **Config** (most Security Hub controls are Config rules underneath) |

**Why both:** Config gives exact, per-resource evidence and history (it showed W3/W4/W5 NON_COMPLIANT).
Security Hub gives the dashboard and severity (S3.2 CRITICAL, EC2.18 HIGH). **Gap:** neither connects findings
into an attack path, which is the value a graph-based CNAPP such as Wiz adds.

### ACM vs manually managed TLS certificates [BONUS]

| | **ACM (selected)** | Let's Encrypt + cert-manager (in cluster) | Bought certificate, uploaded by hand |
|---|---|---|---|
| Cost | free (public certificates) | free | paid yearly |
| Renewal | automatic (DNS-validated) | automatic (cert-manager) | manual, risk of expiry |
| Private key | never leaves AWS, can't be exported | a Kubernetes Secret | a file you have to protect |
| Termination point | ALB (native) | in-cluster ingress (NGINX/Envoy) | wherever you upload it |
| Extra components | none | cert-manager + an issuer + DNS solver | none |

**Why ACM:** TLS ends at the ALB, which ACM attaches to natively. Renewal is automatic, the key can't leak, and
there's nothing extra to run in the cluster. **Downside:** ACM public certificates can only be used on AWS-integrated
services, not exported to a pod.

---

## Service-by-service records

Each record covers: **Purpose** · **Used here** · **Why selected / problem solved** · **Integrates with** ·
**Alternatives** · **Pros / cons** · **Cost / ops**.

### Compute and containers

#### Amazon EKS: `wiz-exercise-eks` [REQ]
- **Purpose:** managed Kubernetes control plane.
- **Used here:**
  - Kubernetes 1.36 on standard support
  - private and public API endpoints
  - API authentication mode
  - KMS envelope encryption for Secrets
  - api/audit/authenticator logs
  - add-ons: vpc-cni, kube-proxy, eks-pod-identity-agent, coredns
- **Why:** the brief requires Kubernetes in private subnets. EKS removes control-plane operations and integrates with IAM, VPC and ALB.
- **Integrates with:** IAM (access entries, Pod Identity), VPC (CNI gives pods VPC IPs), ALB (controller), CloudWatch (logs), KMS, GuardDuty (EKS audit-log analysis).
- **Alternatives:** ECS, self-managed Kubernetes (see the comparison above).
- **Pros:** real Kubernetes, managed HA control plane, native audit logs.
- **Cons:** about $73/month for the control plane, 10–15 minutes to create.
- **Note:** the public endpoint is an **accepted risk (E1)**. GitHub-hosted runners have no fixed IPs. Access still needs IAM plus an access entry.

#### EKS managed node group: `wiz-exercise-eks-default`
- **Purpose:** EC2 worker nodes managed by EKS (AMI, draining during updates).
- **Used here:** AL2023, 2 × t3.medium (min 2, max 3), private subnets, launch template with **IMDSv2 hop limit 1** and encrypted 20 GB gp3.
- **Why:** least operational effort that still gives real nodes for the PSA, IMDS and `kubectl` demos.
- **Alternatives:**
  - **Fargate:** no nodes, but no DaemonSets. The brief's "cluster" story is clearer with nodes.
  - **Karpenter:** better autoscaling, but more parts.
  - **Self-managed ASG:** more work.
- **Pros:** managed rolling updates. IMDS hardening stops pods from stealing the node role.
- **Cons:** nodes are your patching responsibility. Inspector reports their CVEs (2 CRITICAL / 17 HIGH per node on 2026-12-01), but replacing them with a newer AMI is on you.
- **Cost:** about $0.0416/h each.

#### EC2: MongoDB VM `wiz-exercise-mongodb` [REQ][W1][W3][W4]
- **Purpose:** hosts the database.
- **Used here:**
  - t3.small, Ubuntu 20.04 (EOL)
  - public subnet with a public IP
  - SSH open to the internet
  - instance role with `ec2:*` and `iam:PassRole *`, wrapped in a permissions boundary
  - IMDSv2, encrypted root disk, SSM agent
- **Why:** *set by the brief*. It creates a realistic "toxic combination" to detect.
- **Integrates with:** Secrets Manager (passwords at boot), S3 (backups), EKS (SG source for 27017), Inspector (via SSM), CloudTrail (its API calls).
- **Alternatives:** a managed DB (production answer).
- **Cost:** about $0.0208/h.

#### Amazon ECR: `tasky`
- **Purpose:** private image registry.
- **Used here:** **immutable tags** (git SHA), scan on push, KMS encryption, keeps 20 images.
- **Why:** same account and region as EKS, IAM-scoped push, no pull secrets needed on nodes.
- **Alternatives:** Docker Hub, GHCR. Both are external, rate-limited, and need extra credentials on the nodes.
- **Pros:** immutable tags guarantee the deployed image is the scanned one.
- **Cost:** about $0.10/GB-month.

#### AWS Load Balancer Controller (Helm chart 3.7.0)
- **Purpose:** turns a Kubernetes `Ingress` into an ALB, and keeps its target groups in sync with pod IPs.
- **Used here:** 2 replicas in `kube-system`. AWS permissions via Pod Identity. Region and VPC passed explicitly, because of IMDS hop limit 1.
- **Alternatives:**
  - NGINX ingress behind an NLB: another proxy hop, and TLS handled in the cluster.
  - The legacy in-tree cloud provider: classic ELB only.
- **Pros:** ALB features (ACM, redirect, WAF) straight from annotations.
- **Cons:** the controller creates resources outside Terraform. That's why `teardown.sh` deletes the Ingress before `terraform destroy`.

#### Application Load Balancer [REQ]
- **Purpose:** public entry point.
- **Used here:**
  - internet-facing in the public subnets
  - `target-type: ip`
  - invalid header fields dropped
  - **[BONUS]** 443 with ACM and a 301 redirect
- **Alternatives:** NLB (see the comparison above).
- **Cost:** about $0.0225/h plus LCUs.

### Data

#### MongoDB 4.4.29 [REQ][W2]
- **Purpose:** the app's datastore, as required by Tasky and the brief.
- **Used here:**
  - installed from the official MongoDB apt repo, pinned with `apt-mark hold`
  - `authorization: enabled`
  - 3 least-privilege users
- **Why 4.4:** EOL since February 2024, so it counts as "outdated". It's the newest line with an Ubuntu 20.04 build that still installs cleanly.
- **Alternatives:** the current MongoDB 7/8 (production), DocumentDB.

#### Amazon S3: `wiz-exercise-mongo-backups-<acct>` [REQ][W5]
- **Purpose:** daily backup target.
- **Used here:**
  - public Get and List (intentional)
  - TLS-only deny
  - SSE, versioning
  - 30-day lifecycle
  - CloudTrail data events
- **Alternatives:** EBS snapshots, AWS Backup (see the comparison above).
- **Pros:** cheap, durable (11 nines), and access is fully visible in the logs.
- **Cost:** negligible at this size.

#### AWS Secrets Manager: `wiz-exercise/mongodb`, `wiz-exercise/tasky-app`
- **Purpose:** store the DB passwords, `MONGODB_URI` and the JWT key.
- **Used here:** generated by Terraform (`random_password`), KMS-encrypted, `recovery_window_in_days = 0` so a lab can be recreated straight away. Read by the VM at boot and by the deploy job, which syncs it into a K8s Secret.
- **Why:** keeps secrets out of user data, the Git history and pipeline logs. Each reader is scoped by IAM to exactly one secret.
- **Alternatives:**
  - **SSM Parameter Store SecureString:** cheaper (free standard tier), but no built-in rotation.
  - **External Secrets Operator:** syncs into K8s automatically, but it's another component.
  - **Vault:** more power, much more to operate.
- **Cons:** the secret ends up in a K8s Secret too (encrypted with KMS at rest, but readable with cluster-admin, which is the W6 impact).
- **Cost:** $0.40 per secret per month.

#### AWS KMS: `alias/wiz-exercise`
- **Purpose:** one customer-managed key for EKS Secrets, CloudWatch Logs, CloudTrail, Secrets Manager and ECR.
- **Why:** you control the key policy, and every use is auditable in CloudTrail.
- **Alternatives:** AWS-managed keys (free, but you can't control the policy), or one key per service (finer-grained, more keys).
- **Cost:** $1/month, and a 7-day deletion window on destroy.

### Network

#### Amazon VPC (10.0.0.0/16, 2 AZs) [REQ: private subnets for the cluster]
- Public subnets hold the ALB, the NAT gateway and the VM. Private subnets hold the nodes and pods.
- The default SG is locked down and flow logs are on.
- **Alternatives:** the default VPC, which is all public, so the brief would fail.

#### NAT gateway (single)
- **Purpose:** outbound internet for the private nodes.
- **Trade-off:** one NAT gateway instead of one per AZ saves about $33/month. If AZ a fails, private egress is lost, which is acceptable for a lab.
- **Alternatives:**
  - a NAT instance: cheaper, but you run it
  - VPC endpoints only: no internet at all, but ECR, STS, EKS and more would each need an endpoint
- **Cost:** about $0.045/h plus $0.045/GB processed. The largest fixed cost after EKS.

#### S3 gateway endpoint
- **Purpose:** S3 traffic (backups, ECR layers) skips the NAT.
- **Cost:** free.

#### Security groups
- **MongoDB SG:**
  - 27017 is referenced from the **EKS cluster SG**, not a CIDR, so only cluster workloads can reach the DB. That meets "DB access limited to Kubernetes" [REQ] and holds even if IPs change.
  - 22 is open to the world [W3].
- **Alternatives:** NetworkPolicies, or security groups per pod. Both are more precise, and both are listed as improvements.

### Identity

#### IAM + permissions boundary: `wiz-exercise-workload-boundary` (preventative)
- **Purpose:** an upper limit on what the over-permissive VM role can ever do.
- **Used here:** it denies:
  - instance types outside t3.micro/small/medium
  - `RunInstances` without IMDSv2
  - regions other than us-east-1
  - IAM writes
  - stopping CloudTrail, Config, GuardDuty or flow logs
- **Why:** it keeps W4 real (the VM can still create VMs, as the brief requires) while blocking the worst abuse: crypto-mining with big instances, persistence through IAM, blinding the audit trail.
- **Alternatives:**
  - **SCPs:** organisation-level, stronger, but they need AWS Organizations.
  - **A least-privilege role:** the production fix, but it would remove W4.
- **Verified:** all four boundary denial tests were blocked and logged.

#### GitHub OIDC federation (bootstrap)
- **Purpose:** GitHub jobs get 1-hour (or 2-hour) STS credentials.
- **Used here:** 3 roles, trusted by repo + branch/environment. The trust uses GitHub's **immutable subject** (numeric owner and repo IDs).
- **Alternatives:** IAM access keys stored in GitHub secrets, which are long-lived, leakable and need rotation.
- **Pros:** nothing to steal from the repo, and each role is tied to its trigger. The admin role needs an approved `infra-production` deployment.

#### EKS access entries
- **Purpose:** map IAM principals to Kubernetes permissions.
- **Why:** they're managed through the API and visible in CloudTrail. There's no `aws-auth` ConfigMap that a bad edit could lock everyone out of. `bootstrap_cluster_creator_admin_permissions = false` removes the hidden creator admin.
- **Alternatives:** the `aws-auth` ConfigMap (legacy).

#### EKS Pod Identity
- **Purpose:** gives a ServiceAccount an IAM role (here, the LB controller).
- **Why:** simpler than IRSA. There's no per-cluster OIDC provider, and roles can be reused across clusters.
- **Alternatives:** IRSA (still common), or the node instance role, which would give every pod those permissions.
- **Note:** the Tasky app itself needs no AWS access, so it has no IAM role.

### Security and audit [REQ: audit logging, ≥1 preventative, ≥1 detective]

#### AWS CloudTrail: `wiz-exercise-trail` (audit)
- **Used here:**
  - multi-region, log-file validation, KMS
  - delivered to an S3 audit bucket and to CloudWatch Logs
  - management events, plus **data events on the backup bucket** (that's how anonymous downloads become visible)
- **Why:** the single source of truth for "who called which AWS API".
- **Alternatives:** CloudTrail Lake (queryable, costs more), or the default 90-day event history (no S3 copy, no data events).
- **Cost:** the first copy of management events is free. Data events cost about $0.10 per 100k events.

#### EKS control-plane logs (audit)
- api, audit and authenticator logs go to CloudWatch for 30 days. They captured the W6 token abuse: the service account listing secrets.
- `scheduler` and `controllerManager` are left off, because they add cost but no audit value.

#### VPC flow logs (audit/detective)
- ALL traffic goes to CloudWatch Logs. Used for network forensics: SSH brute force, traffic to 27017.

#### AWS Config (detective)
- A recorder limited to 10 resource types to keep cost predictable, plus 10 managed rules.
- If an account already has a recorder, it's reused automatically (preflight).
- **Cost:** per configuration item recorded and per rule evaluation. Small at this scale.

#### Amazon GuardDuty (detective)
- Threat detection from CloudTrail, DNS, flow logs and **EKS audit logs**.
- Raised `Policy:S3/BucketAnonymousAccessGranted` for W5. It did **not** flag the W6 token abuse, and that gap is documented.
- **Alternatives:** third-party detection and response.
- **Cost:** based on the volume of events analysed.

#### Amazon Inspector v2 (detective)
- Scans EC2 (via SSM) and ECR images for CVEs, and re-scans when new CVEs are published.
- Found 3,000+ package CVEs on the VM [W1]. It **missed** MongoDB from the third-party apt repo [W2], which is documented.
- **Alternatives:** Trivy alone covers the image in CI, but not a running VM.

#### AWS Security Hub (detective)
- The AWS Foundational Security Best Practices standard, aggregating GuardDuty, Inspector and Config. See the comparison above.

#### CloudWatch metric filters + alarms + SNS (detective)
- Four filters on CloudTrail logs: `UnauthorizedAPICalls`, `AuditTamperAttempts`, `S3PolicyOrPABChanges`, `SecurityGroupChanges`. Each has an alarm to SNS, with an e-mail subscription if `ALERT_EMAIL` is set.
- **Alternatives:** EventBridge rules, which are lower latency and can trigger automation.

### Delivery

#### Terraform 1.15.8, AWS provider 6.74.0
- Own modules: network, eks, mongodb-vm, backup-bucket, ecr, security. Every line is explainable, unlike a large community module.
- State lives in S3 with **native S3 locking**, so no DynamoDB table.
- See the comparison above.

#### GitHub Actions: `infra.yml`, `app.yml`, `security.yml` [REQ: ≥2 pipelines with security controls]
- See the comparison above and the end-to-end doc §10.

#### Docker multi-stage build
- Separate build, test and release stages. The runtime image is about 56 MB (local build), Alpine-based, non-root (UID 10001), with a read-only root filesystem in Kubernetes.
- **Alternatives:**
  - **distroless:** smaller attack surface, but no shell for the `kubectl exec cat wizexercise.txt` demo.
  - **scratch:** same issue.
- Alpine was chosen for that demo and for `apk upgrade` patching.

#### Checkov 3.4.11 (IaC gate)
- **Blocking** in CI for Terraform and Kubernetes. Every intentional weakness has an inline `#checkov:skip` with a reason, so the gate stays strict for everything else.
- **Observed gap:** it missed open SSH, which Trivy caught, so two scanners run.

#### Trivy 0.76.2
- The image gate (blocking), IaC config (report) and a CycloneDX SBOM. See the comparison above.

#### govulncheck v1.10.0
- Reports only vulnerabilities that the code can actually *reach*, so it gives fewer false positives than a manifest scan.
- It caught a transitive quic-go issue and CI toolchain drift (Go 1.26.0 vs 1.27).

#### CodeQL (SAST) and gitleaks v8.30.1 (secrets)
- **CodeQL:** found the cookie flags issue (A2). Its SQL-injection alerts were triaged as false positives.
- **gitleaks:** scans the full Git history on every PR and push.
- **Alternatives:** Semgrep (SAST), TruffleHog (secrets).

#### Dependabot
- Weekly updates for gomod, docker, github-actions and terraform, so pinned versions don't silently age.

### Bonus: subdomain HTTPS

#### Amazon Route 53: zone `lab.todo.college` [BONUS]
- **Purpose:** authoritative DNS for the app's subdomain.
- **Used here:**
  - created by the bootstrap stack, so it survives teardown
  - delegated from GoDaddy with 4 `NS` records
  - an alias `A` record to the ALB, written by the deploy job
  - ACM validation records, written by Terraform
- **Why a subdomain:** only `lab.` is delegated, so the apex stays at GoDaddy. Each AWS account can have its own subdomain (`lab.`, `cloudlabs.`), and both can run at the same time. Propagation takes minutes, not hours.
- **Alternatives:**
  - **Keep all DNS at GoDaddy:** no alias to the ALB, so you'd need a CNAME (impossible at an apex) and manual edits on every redeploy, because the ALB name changes.
  - **Delegate the whole domain:** one account at a time.
- **Cost:** $0.50/month per zone, plus about $0.40 per million queries.

#### AWS Certificate Manager: certificate for `lab.todo.college` [BONUS]
- **Purpose:** the TLS certificate for the ALB's 443 listener.
- **Used here:** DNS-validated by Terraform, and created only when preflight confirms the delegation, so validation can't hang. Policy `ELBSecurityPolicy-TLS13-1-2-2021-06`.
- **Why:** see the comparison above. It's free, auto-renewed, and the key never leaves AWS.
- **Cost:** free.

---

## What I would change for production

| Lab choice | Production choice | Why it isn't done here |
|---|---|---|
| MongoDB 4.4 on a public EC2 VM, SSH open | DocumentDB/Atlas in private subnets, or a patched VM reached via SSM Session Manager, no SSH | W1–W3 are required |
| VM role `ec2:*` + `PassRole *` | least-privilege role, SCP guardrails | W4 is required |
| Public backup bucket | private bucket, KMS, Object Lock, cross-account copy | W5 is required |
| App SA = cluster-admin, token mounted | dedicated SA with no RBAC, `automountServiceAccountToken: false` | W6 is required |
| Public EKS endpoint (0.0.0.0/0) | private endpoint + self-hosted runners, or a CIDR allow-list | GitHub-hosted runners have no fixed IPs |
| One NAT gateway | one per AZ | cost |
| HTTP-only (main) | HTTPS everywhere + HSTS + WAF | added as **[BONUS]** (HSTS/WAF not done) |
| No NetworkPolicies | default-deny NetworkPolicies | would block the attack-path demo |
| Native AWS tools reported separately | a CNAPP (e.g. Wiz) correlating them into attack paths | no Wiz tenant was provided |
