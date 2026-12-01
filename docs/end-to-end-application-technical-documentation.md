# Tasky on AWS: end-to-end technical documentation

How the whole system works, from an empty AWS account to a user saving a todo, and what each piece does.
Companion document (why each service was chosen): [aws-resources-and-technology-selection.md](aws-resources-and-technology-selection.md).

**Labels used throughout**

| Label | Meaning |
|---|---|
| **[REQ]** | Required by the Wiz Technical Exercise v4 |
| **[Wn]** | An **intentional** weakness the exercise asks for (W1–W6). Kept on purpose, detected by the controls in §11 |
| **[BONUS]** | Added on top of the exercise (subdomain HTTPS, portability, extra hardening). Not required |

Region `us-east-1`. Resource prefix `wiz-exercise`. Account IDs are shown as `<acct>`.

---

## Contents
1. [Architecture](#1-architecture)
2. [Request flow: browser → app → database](#2-request-flow-browser--app--database)
3. [AWS components and their configuration](#3-aws-components-and-their-configuration)
4. [Network: VPC, subnets, routing, security groups](#4-network-vpc-subnets-routing-security-groups)
5. [Container image](#5-container-image)
6. [Kubernetes on EKS](#6-kubernetes-on-eks)
7. [MongoDB: installation, authentication, connectivity](#7-mongodb-installation-authentication-connectivity)
8. [Backups to S3](#8-backups-to-s3)
9. [Terraform](#9-terraform)
10. [Repository and CI/CD pipelines](#10-repository-and-cicd-pipelines)
11. [Security scanning and cloud-native controls](#11-security-scanning-and-cloud-native-controls)
12. [Subdomain, DNS and TLS (BONUS)](#12-subdomain-dns-and-tls-bonus)
13. [Deployment, validation, monitoring, troubleshooting](#13-deployment-validation-monitoring-troubleshooting)
14. [Complete execution flow (commands)](#14-complete-execution-flow-commands)

---

## 1. Architecture

```mermaid
flowchart LR
  user([User browser])
  subgraph GH[GitHub: raja-test96/technical-exercise]
    infra[infra.yml]
    app[app.yml]
    sec[security.yml]
  end
  subgraph AWS[AWS account, us-east-1]
    subgraph VPC[VPC 10.0.0.0/16, 2 AZs]
      subgraph PUB[Public subnets 10.0.0.0/24, 10.0.1.0/24]
        alb[ALB, internet-facing<br/>created by AWS LB Controller]
        nat[NAT gateway]
        vm[MongoDB VM t3.small<br/>Ubuntu 20.04 W1 · MongoDB 4.4.29 W2<br/>SSH 0.0.0.0/0 W3 · role ec2:* W4]
      end
      subgraph PRIV[Private subnets 10.0.10.0/23, 10.0.12.0/23]
        nodes[EKS managed nodes 2 × t3.medium<br/>Tasky pods ×2, SA = cluster-admin W6]
      end
    end
    eks[EKS control plane 1.36]
    ecr[(ECR: tasky)]
    s3b[(S3 backups<br/>public read + list W5)]
    sm[(Secrets Manager)]
    r53[(Route 53 zone<br/>lab.todo.college BONUS)]
    acm[(ACM certificate BONUS)]
    secsvc[CloudTrail · Config · GuardDuty<br/>Inspector · Security Hub · CloudWatch]
  end
  user -- HTTP 80 / HTTPS 443 --> alb
  alb -- target-type ip :8080 --> nodes
  nodes -- 27017, from cluster SG only --> vm
  vm -- daily mongodump --> s3b
  nodes --- eks
  infra -- OIDC: plan / apply roles --> AWS
  app -- OIDC: deploy role --> ecr
  app -- kubectl --> eks
  r53 -. alias A .-> alb
  acm -. certificate .-> alb
```

**In one paragraph:**
1. Users reach an internet-facing **Application Load Balancer**.
2. The ALB forwards to two **Tasky** pods (a Go web app) running on **EKS** nodes in **private subnets**.
3. The pods store users and todos in **MongoDB 4.4**, which runs on an **EC2 VM** in a public subnet.
4. The VM dumps the database every night to an **S3 bucket** that anyone can read and list (an intentional weakness).
5. Everything is created by **Terraform**, run from **GitHub Actions** through short-lived OIDC credentials.
6. AWS-native audit, preventative and detective controls watch the whole account.

---

## 2. Request flow: browser → app → database

```mermaid
sequenceDiagram
  participant B as Browser
  participant D as DNS (Route 53, BONUS)
  participant A as ALB (public subnets)
  participant P as Tasky pod :8080 (private subnet)
  participant M as MongoDB VM :27017
  B->>D: resolve lab.todo.college
  D-->>B: ALB IP addresses (alias A record)
  B->>A: GET http://… :80
  A-->>B: 301 → https:// (only when TLS is on)
  B->>A: HTTPS :443, TLS terminates here (ACM cert)
  A->>P: HTTP to the pod IP :8080 (target-type ip)
  P->>P: Gin router: /, /signup, /login, /todos/:userid …
  P->>M: MongoDB wire protocol, user "tasky", authSource=admin
  M-->>P: documents from db go-mongodb
  P-->>A: HTML / JSON (+ JWT cookie "token" on login)
  A-->>B: response
```

**Step by step:**
1. **Name resolution.** Without TLS, users open the ALB DNS name (`k8s-tasky-tasky-….elb.amazonaws.com`). With the **[BONUS]** subdomain, `lab.todo.college` resolves through GoDaddy's NS delegation to the Route 53 zone, whose alias `A` record points at the ALB.
2. **Load balancer.** The ALB has listeners on **80**, plus **443** with TLS. With TLS on, port 80 only answers `301 → https`. The ALB drops invalid header fields.
3. **To the pod.** The ALB sends traffic straight to **pod IPs** (`target-type: ip`), not to node ports. The AWS Load Balancer Controller keeps the target group in sync with the pod endpoints, and health checks hit `GET /`.
4. **In the app.** Gin (Go) serves the HTML page and these JSON APIs (`application/tasky/main.go`):
   - `POST /signup`, `POST /login`: create or check a user (bcrypt hash). Both issue a JWT in cookie `token`, signed with `SECRET_KEY`.
   - `GET /todos/:userid`, `POST /todo/:userid`, `PUT /todo`, `DELETE /todo/:userid/:id`, `DELETE /todos/:userid`
5. **To the database.** The pod reads `MONGODB_URI` from a Kubernetes Secret:
   ```
   mongodb://tasky:<pw>@<vm-private-ip>:27017/go-mongodb?authSource=admin
   ```
   The connection goes from the pod's VPC IP to the VM's **private** IP. The VM's security group allows 27017 **only from the EKS cluster security group**.
6. **Data.** The app uses database `go-mongodb`, collections `user` and `todos`.

> Known app weaknesses, documented and not fixed: **A1 (IDOR)**, where `:userid` isn't checked against the JWT, and **A2**, where cookies lack `Secure`/`HttpOnly`. See [security/security-findings.md](../security/security-findings.md).

---

## 3. AWS components and their configuration

| Component | Name / config | Source |
|---|---|---|
| VPC + subnets + NAT | `wiz-exercise`, 10.0.0.0/16, 2 public + 2 private subnets, 1 NAT gateway | `modules/network` |
| EKS cluster | `wiz-exercise-eks`, Kubernetes **1.36**, standard support, API auth mode, KMS-encrypted Secrets, logs api/audit/authenticator (30 days) | `modules/eks` |
| Node group | `wiz-exercise-eks-default`, AL2023, **2 × t3.medium** (min 2, max 3), 20 GB gp3 encrypted, IMDSv2 hop limit 1 | `modules/eks` |
| EKS add-ons | vpc-cni, kube-proxy, eks-pod-identity-agent, coredns | `modules/eks` |
| AWS Load Balancer Controller | Helm chart **3.7.0**, 2 replicas, IAM via **EKS Pod Identity** | `scripts/install-platform.sh`, `modules/eks` |
| ALB | created by the controller from `kubernetes/ingress.yaml` (or `ingress-tls.yaml`) | Kubernetes |
| MongoDB VM | `wiz-exercise-mongodb`, **t3.small**, Ubuntu 20.04 (focal), public IP, 20 GB gp3 encrypted, IMDSv2 | `modules/mongodb-vm` |
| VM IAM role | `wiz-exercise-mongodb-role`: `ec2:*`, `iam:PassRole *` **[W4]**, plus read-secret / write-backups, SSM core, permissions boundary | `modules/mongodb-vm`, `modules/security` |
| Backup bucket | `wiz-exercise-mongo-backups-<acct>`: public Get/List **[W5]**, TLS-only, SSE, versioning, 30-day expiry | `modules/backup-bucket` |
| ECR | `tasky`: **immutable tags**, scan on push, KMS, keeps 20 images | `modules/ecr` |
| Secrets Manager | `wiz-exercise/mongodb` (3 DB users), `wiz-exercise/tasky-app` (`MONGODB_URI`, `SECRET_KEY`), KMS | `environments/dev/main.tf` |
| KMS | `alias/wiz-exercise`: one customer key for EKS Secrets, logs, CloudTrail, Secrets Manager, ECR | `modules/security/kms.tf` |
| Audit, detection | CloudTrail, Config (10 rules), GuardDuty, Inspector, Security Hub, 4 CloudWatch alarms, SNS, VPC flow logs | `modules/security`, `modules/network` |
| Pipeline identity | bootstrap: state bucket `wiz-exercise-tfstate-<acct>-us-east-1`, GitHub OIDC provider, roles `wiz-exercise-gha-{infra-plan,infra-apply,app-deploy}` | `bootstrap/` |
| **[BONUS]** DNS, TLS | Route 53 zone `lab.todo.college` (bootstrap), ACM certificate (dev `tls.tf`) | §12 |

---

## 4. Network: VPC, subnets, routing, security groups

```
VPC 10.0.0.0/16 (DNS hostnames + support on)
├── AZ a ─ public  10.0.0.0/24   ← NAT gateway, MongoDB VM (public IP), ALB nodes
│        └ private 10.0.10.0/23  ← EKS nodes + pods (VPC CNI: pods get VPC IPs)
└── AZ b ─ public  10.0.1.0/24   ← ALB nodes
         └ private 10.0.12.0/23  ← EKS nodes + pods

Route table "public":  0.0.0.0/0 → Internet Gateway ; S3 prefix list → S3 gateway endpoint
Route table "private": 0.0.0.0/0 → NAT gateway      ; S3 prefix list → S3 gateway endpoint
```

| Item | What it does |
|---|---|
| **Internet Gateway** | Internet access for public subnets (ALB, VM, NAT) |
| **NAT gateway** (1, in AZ a) | Outbound-only internet for private nodes: image pulls and AWS APIs. One NAT saves cost; if AZ a fails, private egress is lost, which is acceptable for a lab |
| **S3 gateway endpoint** | S3 traffic (backups, ECR layers) stays on the AWS network and avoids NAT charges |
| **Subnet tags** | `kubernetes.io/role/elb=1` (public) tells the LB controller where to place internet-facing ALBs. `kubernetes.io/role/internal-elb=1` marks private subnets |
| **Default SG** | Locked down (no rules), a CIS best practice |
| **VPC flow logs** | ALL traffic → CloudWatch Logs (KMS-encrypted). Shows SSH brute force and any traffic to 27017 |

**Security groups**

| SG | Inbound | Why |
|---|---|---|
| `wiz-exercise-mongodb-sg` | 22/tcp from `0.0.0.0/0` **[W3]** | Required weakness |
| | 27017/tcp **from the EKS cluster SG only** [REQ] | "DB access restricted to Kubernetes". The pods sit on node ENIs carrying the cluster SG, so only cluster workloads can connect |
| | Outbound: all | apt repositories, Secrets Manager, S3 |
| EKS cluster SG (created by EKS) | from itself + control plane | Node, pod and control-plane traffic |
| ALB SGs (created by the controller) | 80 (and 443 with TLS) from `0.0.0.0/0` | Public entry point. The controller adds a rule letting the ALB reach pod IPs |

`mongod` listens on `0.0.0.0` (`bindIp`), but the security group is what limits who can connect. A stateful firewall in front of the host is the actual network control.

---

## 5. Container image

File: `application/tasky/Dockerfile`, a **multi-stage** build.

| Stage | Base | What happens |
|---|---|---|
| `build` | `golang:1.27-alpine` | `go mod download` (cached layer), static build `CGO_ENABLED=0 -trimpath -ldflags="-s -w"` |
| `test` | from `build` | `go vet -structtag=false ./...` and `go test ./...`. Run with `docker build --target test` |
| `release` | `alpine:3.24` | `apk upgrade`, user/group **10001**, copy the binary and `assets/`, write **`/app/wizexercise.txt`**, `USER 10001`, port 8080 |

`wizexercise.txt` **[REQ]** is written during the build, so it's part of an image layer. It has mode `0444`:

```
Name: Raja
Exercise: Wiz Technical Exercise v4
Application: Tasky (Go + MongoDB) on Amazon EKS
Git commit: <sha>
Image build date (UTC): <timestamp>
```

**What was changed from upstream Tasky** (details in `application/tasky/CHANGES.md`):
- Go 1.19 → 1.27 and Alpine 3.17 → 3.24
- `dgrijalva/jwt-go` → `golang-jwt/jwt/v4`
- the app no longer logs the Mongo password (URI redaction)
- it refuses to start without `SECRET_KEY`
- context-leak fix
- unit tests added

Result: Trivy went from **2 CRITICAL / 90 HIGH → 0** and govulncheck from **14 → 0**.

**Image tag** = the full git commit SHA, pushed to an ECR repository with **immutable tags**, so a tag can never be overwritten. The pipeline pushes the **exact bytes it scanned**: the image is saved as an artifact after scanning and loaded again in the deploy job.

---

## 6. Kubernetes on EKS

```mermaid
flowchart TB
  subgraph cp[EKS control plane, AWS-managed]
    api[API server: public + private endpoint]
  end
  subgraph ks[namespace kube-system]
    lbc[aws-load-balancer-controller ×2<br/>Pod Identity role]
    dns[coredns]
  end
  subgraph ns[namespace tasky · PSA enforce=baseline, warn/audit=restricted]
    sa[ServiceAccount tasky<br/>→ ClusterRoleBinding cluster-admin W6]
    dep[Deployment tasky, 2 replicas]
    svc[Service tasky: ClusterIP 80 → 8080]
    ing[Ingress tasky: class alb]
    sec[Secret tasky-secrets]
    cm[ConfigMap tasky-config]
  end
  ing --> svc --> dep
  dep --> sec
  dep --> cm
  dep -.uses.- sa
  lbc -- watches Ingress, creates/updates --> alb[(ALB)]
```

| Manifest | Key settings |
|---|---|
| `kubernetes/namespace.yaml` | `tasky`, Pod Security Admission `enforce: baseline` (privileged pods rejected), `warn/audit: restricted` |
| `kubernetes/rbac.yaml` | ServiceAccount `tasky`, **ClusterRoleBinding `tasky-cluster-admin` → `cluster-admin`** **[W6][REQ]**, token automounted |
| `kubernetes/configmap.yaml` | `GIN_MODE=release` |
| `kubernetes/deployment.yaml` | 2 replicas, rolling update (`maxUnavailable 0`), spread across nodes. `runAsNonRoot` 10001, seccomp RuntimeDefault, read-only root FS, all capabilities dropped. Requests 100m/64Mi, limits 1 CPU/256Mi. Readiness and liveness probes on `/`. **`MONGODB_URI` from the Secret** [REQ] |
| `kubernetes/service.yaml` | ClusterIP, port 80 → named port `http` (8080). Not exposed directly |
| `kubernetes/ingress.yaml` | class `alb`, `internet-facing`, `target-type: ip`, HTTP 80 [REQ] |
| `kubernetes/ingress-tls.yaml` **[BONUS]** | the same plus 443, ACM certificate, `ssl-redirect: 443`, TLS 1.2/1.3 policy |

**Access to the cluster.** The authentication mode is **API** (EKS access entries, not the old `aws-auth` ConfigMap). The creator gets **no** automatic admin. Admins are listed explicitly:
- the two GitHub roles (`gha-infra-apply`, `gha-app-deploy`)
- the human in `CLUSTER_ADMIN_PRINCIPALS_JSON`

Each gets the `AmazonEKSClusterAdminPolicy` access policy.

**How the LB controller gets AWS permissions.** EKS Pod Identity maps the `kube-system/aws-load-balancer-controller` ServiceAccount to the IAM role `wiz-exercise-eks-aws-lb-controller`. Its policy is the vendored upstream v3.7.0 policy. Nodes enforce IMDSv2 with hop limit 1, so pods can't read node credentials. That's why the Helm values pass `region` and `vpcId` explicitly.

**Kubernetes Secrets** are encrypted at rest with the customer KMS key (EKS envelope encryption).

---

## 7. MongoDB: installation, authentication, connectivity

**Provisioning chain**

```mermaid
flowchart LR
  tf[Terraform aws_instance] -->|user data, no secrets| ud[user-data.sh.tftpl]
  ud -->|writes /etc/wiz-mongo.env<br/>+ 2 scripts| boot[/usr/local/sbin/mongo-bootstrap.sh<br/>= database/installation/install-mongodb.sh/]
  boot -->|GetSecretValue| sm[(Secrets Manager<br/>wiz-exercise/mongodb)]
  boot --> apt[MongoDB 4.4 apt repo<br/>install 4.4.29 + apt-mark hold]
  boot --> users[create users admin / tasky / backup]
  boot --> timer[systemd mongo-backup.timer]
```

1. **AMI.** The newest Canonical `ubuntu-focal-20.04` image, found with `include_deprecated = true` because focal images are past their deprecation date **[W1]**.
2. **User data** holds only non-secret settings: region, secret ARN, bucket, version, schedule. It also carries the two scripts, base64-encoded.
3. **`install-mongodb.sh`** (idempotent, with a done-marker at `/var/lib/mongo-bootstrap.done`):
   - Waits for the dpkg lock, which Ubuntu's own boot jobs hold (`DPkg::Lock::Timeout=900`).
   - Installs AWS CLI v2, adds the MongoDB **4.4** repo and installs **4.4.29**, then `apt-mark hold`s it **[W2]**.
   - Writes `/etc/mongod.conf`: `bindIp 0.0.0.0`, `security.authorization: enabled` [REQ].
   - Reads passwords from **Secrets Manager**, so they never appear in user data, and creates three users:

     | User | Role | Used by |
     |---|---|---|
     | `admin` | `root` (admin db) | operators |
     | `tasky` | `readWrite` on `go-mongodb` | the app (least privilege) |
     | `backup` | `backup` | `mongodump` |

   - Installs the backup service and timer (see §8).
4. **How the app connects.** Terraform builds `MONGODB_URI` from the **app password and the VM's private IP** and stores it in `wiz-exercise/tasky-app`. The deploy script copies it into the Kubernetes Secret `tasky-secrets`, and the pod receives it as the env var `MONGODB_URI` [REQ].

---

## 8. Backups to S3

```mermaid
sequenceDiagram
  participant T as systemd timer (daily 02:00 UTC, ±5 min)
  participant S as mongo-backup.sh
  participant SM as Secrets Manager
  participant M as mongod
  participant B as S3 wiz-exercise-mongo-backups-<acct>
  T->>S: start mongo-backup.service
  S->>SM: GetSecretValue (backup user)
  S->>M: mongodump --archive --gzip (user backup)
  S->>B: aws s3 cp → backups/mongodb-<UTC ts>.archive.gz (via S3 gateway endpoint)
  S->>S: delete local copies older than 3 days
```

| Setting | Value |
|---|---|
| Schedule | `OnCalendar=*-*-* 02:00:00 UTC`, `RandomizedDelaySec=300`, `Persistent=true` (catches up after downtime) [REQ: daily] |
| Credentials | `backup` user. The password goes into a temporary `0600` config file, never on the command line |
| VM permissions | `s3:PutObject` on `backups/*` and `s3:ListBucket` only |
| Bucket policy | `IntentionalWeaknessPublicRead` (`s3:GetObject` for `*`) and `IntentionalWeaknessPublicList` (`s3:ListBucket` for `*`) **[W5][REQ]**. `DenyInsecureTransport` blocks plain HTTP |
| Bucket hygiene | SSE, versioning, expiry after 30 days (noncurrent versions after 7), abort incomplete uploads after 1 day |
| Visibility | CloudTrail **data events** log every anonymous `GetObject`/`ListObjects` with the source IP |

Anyone can run `curl "https://wiz-exercise-mongo-backups-<acct>.s3.amazonaws.com/?list-type=2"` and download a full dump. That's exactly the risk the exercise wants to demonstrate.

---

## 9. Terraform

```
infrastructure/terraform/
├── bootstrap/                 # once per account, local state (workspace per account)
│   └── main.tf                # state bucket, GitHub OIDC provider, 3 pipeline roles, [BONUS] Route 53 zone
├── environments/dev/          # the environment (remote state in S3)
│   ├── main.tf                # wires the modules, Secrets Manager, cluster admins
│   ├── tls.tf                 # [BONUS] ACM certificate + DNS validation
│   ├── variables.tf · outputs.tf · versions.tf · terraform.tfvars
└── modules/
    ├── network/  eks/  mongodb-vm/  backup-bucket/  ecr/  security/
```

| Topic | Implementation |
|---|---|
| Versions | Terraform **1.15.8**, AWS provider **6.74.0** (`.terraform.lock.hcl` committed) |
| State | S3 bucket `wiz-exercise-tfstate-<acct>-us-east-1`: versioned, encrypted, TLS-only, private, `prevent_destroy`. **Native S3 locking** (`use_lockfile`), so no DynamoDB table is needed |
| Inputs | Defaults in `terraform.tfvars`. Account-specific values come from GitHub variables as `TF_VAR_*`: SSH public key, cluster admins, alert email, `APP_DOMAIN` |
| Default tags | Every resource is tagged `Project=wiz-exercise` |
| Intentional weaknesses | Marked in code with `INTENTIONAL WEAKNESS [Wn]` and explained `#checkov:skip` comments |
| Portability **[BONUS]** | `scripts/preflight.sh` (before each plan and apply) reuses an existing Config recorder, skips GuardDuty and Security Hub if they're already on, fails fast on account-level S3 Block Public Access, and decides `enable_tls` |

**Provisioning order** (Terraform works it out from the dependencies):

```
KMS key ─► network ─► EKS cluster ─► add-ons (vpc-cni, kube-proxy, pod-identity) ─► node group ─► coredns
        ─► secrets ─► MongoDB VM (needs the EKS cluster SG + secrets)
        ─► backup bucket, ECR, CloudTrail, Config, GuardDuty, Inspector, Security Hub, alarms
        ─► [BONUS] ACM certificate + validation records (only when TLS is on)
```

After `terraform apply`, `scripts/install-platform.sh` installs the AWS Load Balancer Controller with Helm.

---

## 10. Repository and CI/CD pipelines

```
application/tasky/     Go app, Dockerfile, tests, CHANGES.md
database/              install-mongodb.sh, mongo-backup.sh, container test harness
infrastructure/        Terraform (bootstrap, environments/dev, modules)
kubernetes/            namespace, rbac, configmap, deployment, service, ingress(+tls)
scripts/               bootstrap, configure-github, preflight, install-platform, deploy-app, verify-deployment, teardown
.github/workflows/     infra.yml, app.yml, security.yml   + dependabot.yml
docs/  security/       documentation, findings, threat model, evidence
```

**How GitHub reaches AWS:** OIDC, with no stored keys.

| Role | Who can assume it (trust policy `sub`) | Permissions |
|---|---|---|
| `wiz-exercise-gha-infra-plan` | PRs and `main` of this repo | ReadOnlyAccess + state bucket |
| `wiz-exercise-gha-infra-apply` | only jobs in environment **`infra-production`** (needs your approval) | AdministratorAccess |
| `wiz-exercise-gha-app-deploy` | only environment **`app-production`** (main only) | push to ECR `tasky`, describe one cluster, read one secret, **[BONUS]** DNS records in one zone |

The trust uses GitHub's **immutable subject**, `repo:raja-test96@<owner-id>/technical-exercise@<repo-id>:…`, so a renamed or recreated repo with the same name can't assume the roles.

```mermaid
flowchart LR
  subgraph infra.yml
    a1[fmt · validate · shellcheck] --> a2[Checkov BLOCKING<br/>+ Trivy config report] --> a3[preflight] --> a4[terraform plan]
    a4 -->|main only| a5{{approval<br/>infra-production}} --> a6[apply] --> a7[install LB controller] --> a8[start app.yml]
  end
  subgraph app.yml
    b1[gofmt · vet · test -race · govulncheck] --> b2[docker build · check wizexercise.txt<br/>Trivy BLOCKING · SBOM · Checkov K8s]
    b2 -->|main only| b3[push to ECR] --> b4[deploy-app.sh] --> b5[verify-deployment.sh]
  end
  subgraph security.yml
    c1[gitleaks: full history] 
    c2[CodeQL Go]
  end
  a8 --> b1
```

| Workflow | Triggers | Notes |
|---|---|---|
| `infra.yml` | PR, push to `main` (infra paths), manual `apply`/`destroy` | Plans never lock state. Apply re-plans after approval (the plan file contains secrets, so it isn't uploaded). `destroy` runs `teardown.sh` |
| `app.yml` | PR, push to `main` (app/k8s paths), manual, **started by infra after apply** | The deploy job runs only on `main`, in environment `app-production` |
| `security.yml` | PR, push, weekly schedule | Required checks |
| Dependabot | weekly | gomod, docker, github-actions, terraform |

**Repository controls** (`scripts/configure-github.sh`):
- branch protection on `main`: 1 review, 5 required checks, linear history, no force pushes
- secret scanning with push protection
- Dependabot alerts
- the default `GITHUB_TOKEN` is read-only
- every third-party action is pinned to a **commit SHA**, and scanner images are pinned by **digest**

---

## 11. Security scanning and cloud-native controls

**In the pipeline (shift-left)**

| Tool | Scans | Gate |
|---|---|---|
| Checkov 3.4.11 | Terraform + Kubernetes manifests | **Blocking**. Intentional weaknesses have explained inline skips |
| Trivy 0.76.2 | IaC config (report); container image (**blocking** on fixable HIGH/CRITICAL); CycloneDX SBOM | Image gate |
| govulncheck v1.10.0 | Go dependencies, *reachable* vulnerabilities only | Blocking |
| CodeQL | Go source (SAST) | Results in the Security tab |
| gitleaks v8.30.1 | Secrets in the full git history | Blocking |
| shellcheck | All shell scripts | Blocking |

**In AWS [REQ: audit logging, ≥1 preventative, ≥1 detective]**

| Type | Control | Detail |
|---|---|---|
| Audit | **CloudTrail** `wiz-exercise-trail` | multi-region, log-file validation, KMS, → S3 audit bucket + CloudWatch Logs. Management events + **S3 data events on the backup bucket** |
| Audit | **EKS control-plane logs** | api, audit, authenticator → CloudWatch (30 days) |
| Audit | **VPC flow logs** | all traffic |
| Preventative | **Permissions boundary** `wiz-exercise-workload-boundary` on the VM role | denies instance types other than t3.micro/small/medium, `RunInstances` without IMDSv2, other regions, IAM writes, and tampering with CloudTrail/Config/GuardDuty/flow logs. The VM can still create VMs, so W4 stays real |
| Preventative | EBS default encryption, ECR immutable tags, S3 TLS-only, PSA baseline, IMDSv2 everywhere, CI gates | |
| Detective | **AWS Config**: recorder + 10 managed rules | e.g. `restricted-ssh`, `s3-bucket-public-read-prohibited`, `iam-policy-no-statements-with-full-access`, `ec2-instance-no-public-ip`, `eks-endpoint-no-public-access` |
| Detective | **GuardDuty** (+ EKS audit-log monitoring) | threats, e.g. anonymous S3 access |
| Detective | **Inspector v2** (EC2 + ECR) | CVEs on the VM and in images |
| Detective | **Security Hub** (AWS Foundational Security Best Practices) | aggregated posture findings |
| Detective | **CloudWatch metric filters → alarms → SNS** | `UnauthorizedAPICalls`, `AuditTamperAttempts`, `S3PolicyOrPABChanges`, `SecurityGroupChanges` |

**Verified results (2026-11-28, raw output in `security/evidence/aws-validation-2026-11-28.txt`):**
- Config: 7 NON_COMPLIANT
- GuardDuty: `Policy:S3/BucketAnonymousAccessGranted` (8.0)
- Security Hub: S3.2, EC2.18, EC2.9, EKS.1
- Inspector on the VM: 306 CRITICAL / 1,778 HIGH / 1,269 MEDIUM (306 / 1,791 / 1,278 on the 2026-12-01 deployment). On the ECR image: 0. On each EKS node (2026-12-01): 2 / 17 / 8
- The boundary denied large instances, non-IMDSv2 launches, other regions and `iam:CreateUser`
- The EKS audit log captured the service-account token abuse
- 2 alarms went to ALARM

Gaps that were also observed:
- Inspector missed MongoDB 4.4, which comes from a third-party repo.
- GuardDuty raised nothing for the token abuse.
- Checkov missed open SSH; Trivy caught it.

---

## 12. Subdomain, DNS and TLS (BONUS)

> **[BONUS], not required.** It remediates finding **E2 (HTTP-only ALB)**. W1–W6, the VM, MongoDB and the network are unchanged.
> **Status:** live and verified 2026-12-01 (PRs #7, #8): HTTP→301, HTTPS 200, `CN=lab.todo.college` issued by Amazon,
> TLS 1.3/1.2 only (1.1 rejected), end-to-end round trip OK. Evidence: `security/evidence/tls-validation-2026-12-01.txt`.

```mermaid
flowchart LR
  b([Browser]) -->|1 NS lookup| gd[GoDaddy todo.college<br/>4 NS records 'lab']
  gd -->|2 delegation| r53[Route 53 zone lab.todo.college<br/>bootstrap stack, survives teardown]
  r53 -->|3 alias A| alb[ALB]
  b -->|4 :80| alb
  alb -->|301 https| b
  b -->|5 TLS 1.2/1.3 :443| alb
  acm[ACM certificate lab.todo.college<br/>DNS-validated] -.attached.- alb
  alb -->|6 HTTP inside VPC| pods[Tasky pods :8080]
```

**How it's put together**

| Piece | Where | Behaviour |
|---|---|---|
| Hosted zone `lab.todo.college` | `bootstrap/main.tf` (`aws_route53_zone.app`) | Created once per account, so GoDaddy needs updating only once |
| Delegation | GoDaddy DNS for `todo.college`: 4 `NS` records named `lab` | Manual, the only step outside AWS |
| Gate | `scripts/preflight.sh` | Compares public DNS (`dig NS @1.1.1.1 / @8.8.8.8`) with the zone's name servers. Sets `enable_tls=true` only if they match; otherwise the deploy stays HTTP and the log says what to fix |
| Certificate | `environments/dev/tls.tf` | `aws_acm_certificate` (DNS validation), validation `CNAME` written to the zone, `aws_acm_certificate_validation` waits until `ISSUED` (up to 30 min). Free, renewed automatically |
| Ingress | `kubernetes/ingress-tls.yaml` | listeners 80 + 443, `certificate-arn`, `ssl-redirect: "443"`, `ssl-policy: ELBSecurityPolicy-TLS13-1-2-2021-06` |
| DNS record | `scripts/deploy-app.sh` | After the ALB exists: `UPSERT` alias `A` `lab.todo.college` → ALB (the role can change records only in this zone) |
| Verification | `scripts/verify-deployment.sh` | HTTPS 200 on the domain (pinned to the ALB IP so DNS caches don't matter), HTTP→HTTPS 301, end-to-end signup/todo round trip |
| Cleanup | `scripts/teardown.sh` | Deletes the alias record before the ALB, so no dangling DNS |

**The HTTPS request, step by step**
1. The browser asks for `lab.todo.college`. The `.college` servers point to GoDaddy for `todo.college`, GoDaddy's `NS` records point to the 4 Route 53 servers, and Route 53 answers with the ALB's IPs (alias).
2. A request on `http://` gets **301** to `https://`.
3. The TLS handshake happens at the ALB with the ACM certificate, using TLS 1.2 or 1.3 only. The certificate covers `lab.todo.college` only.
4. The ALB decrypts and forwards plain HTTP to the pod IP on 8080, inside the VPC.

**Limits (say so if asked):** no HSTS, no WAF, no DNSSEC. The app cookies still lack `Secure` (A2). TLS ends at the ALB, so traffic inside the VPC is HTTP.

---

## 13. Deployment, validation, monitoring, troubleshooting

**Validation** (`scripts/verify-deployment.sh`, run by the pipeline after every deploy):
1. `wizexercise.txt` is present **inside the running pod** (`kubectl exec … cat /app/wizexercise.txt`).
2. The app returns `200` through the ALB (or through HTTPS on the domain).
3. An end-to-end check: sign up, create a todo, read it back from MongoDB, clean up.

**Monitoring and logs**

| What | Where |
|---|---|
| App logs | `kubectl -n tasky logs deploy/tasky` (the URI is redacted) |
| K8s API activity | CloudWatch `/aws/eks/wiz-exercise-eks/cluster` (audit) |
| AWS API activity | CloudTrail → CloudWatch Logs, plus 4 alarms → SNS |
| Network | VPC flow logs |
| VM bootstrap / backups | `/var/log/mongo-bootstrap.log`, `journalctl -u mongo-backup`, `systemctl list-timers mongo-backup.timer` |
| Posture / threats / CVEs | Config, GuardDuty, Inspector, Security Hub consoles |

**Troubleshooting:** 12 real issues hit during the build, each with diagnosis and fix, plus a runbook, are in [troubleshooting.md](troubleshooting.md). Frequent ones:
- **Ingress has no address.** Check the LB controller logs.
- **502/503 from the ALB.** Check the pod readiness and the service endpoints.
- **Login fails.** Test 27017 from a pod, and check that the SG rule references the *cluster* SG.
- **`terraform destroy` hangs on the VPC.** Always use `teardown.sh`, which deletes the Ingress (and so the ALB) first.

---

## 14. Complete execution flow (commands)

**A. Once per AWS account**
```bash
aws sts get-caller-identity                              # confirm the target account
APP_DOMAIN=lab.todo.college scripts/bootstrap.sh         # state bucket, OIDC, roles, [BONUS] zone, GitHub variables
scripts/configure-github.sh                              # first time only: branch protection, environments, scanning
# [BONUS] GoDaddy: add the 4 NS records "lab" printed by bootstrap.sh, then:
dig +short NS lab.todo.college @1.1.1.1
```

**B. Deploy everything (one command + one approval)**
```bash
gh workflow run infra.yml -R raja-test96/technical-exercise -f action=apply
# GitHub → Actions → infra → approve "infra-production"
# apply (~20–25 min) → LB controller → app.yml starts: test → build → scan → push → deploy → verify
```

**C. Access and prove the requirements**
```bash
aws eks update-kubeconfig --region us-east-1 --name wiz-exercise-eks
kubectl -n tasky get deploy,pods,svc,ingress -o wide
kubectl -n tasky exec deploy/tasky -- cat /app/wizexercise.txt                       # [REQ]
kubectl auth can-i '*' '*' --as=system:serviceaccount:tasky:tasky                    # yes  [W6]
kubectl -n tasky get ingress tasky -o jsonpath='{.status.loadBalancer.ingress[0].hostname}'   # ALB
curl -s "https://wiz-exercise-mongo-backups-<acct>.s3.amazonaws.com/?list-type=2"     # public list [W5]
ssh -i ~/.ssh/wiz-exercise-mongo ubuntu@<vm-public-ip> 'mongod --version | head -1; lsb_release -d'   # [W1][W2]
curl -sI http://lab.todo.college | head -3; curl -s -o /dev/null -w '%{http_code}\n' https://lab.todo.college/   # [BONUS]
```

**D. Local build (optional)**
```bash
docker build --target test application/tasky                                  # vet + unit tests
docker build --target release --build-arg GIT_SHA=$(git rev-parse --short HEAD) -t tasky:local application/tasky
docker run --rm --entrypoint cat tasky:local /app/wizexercise.txt
```

**E. Tear down**
```bash
gh workflow run infra.yml -R raja-test96/technical-exercise -f action=destroy        # approve; or scripts/teardown.sh
```

The bootstrap stack (state bucket, roles, Route 53 zone) is kept. Its cost is close to zero ($0.50/month for the zone).
