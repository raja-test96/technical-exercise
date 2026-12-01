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

| Requirement | Commands |
|---|---|
| `wizexercise.txt` in the image | `docker run --rm --entrypoint cat <image> /app/wizexercise.txt` |
| …and in the running container | `kubectl -n tasky exec deploy/tasky -- cat /app/wizexercise.txt` |
| Mongo via K8s env var | `kubectl -n tasky get deploy tasky -o jsonpath='{.spec.template.spec.containers[0].env}'` |
| App is cluster-admin | `kubectl auth can-i '*' '*' --as=system:serviceaccount:tasky:tasky` → `yes` |
| Data is in MongoDB | `ssh` to VM → `mongo -u admin -p … --authenticationDatabase admin go-mongodb --eval 'db.todos.find()'` |
| Backups public | `curl "https://<bucket>.s3.amazonaws.com/?list-type=2&prefix=backups/"` (no credentials) |

More: [docs/demo-guide.md](docs/demo-guide.md)

## Bonus: HTTPS on a subdomain (`https://lab.todo.college`)

An **additional** security enhancement on top of the exercise: it remediates finding **E2 (HTTP-only ALB)**.
It changes none of the required pieces: the VM, MongoDB, the network, the public bucket, cluster-admin and
the other intentional weaknesses (W1–W6) are exactly as before. It is fully optional. With no domain configured,
or before the domain is delegated, everything deploys over HTTP exactly as the exercise asks.

**Status:** live and verified on 2026-12-01 (raw output: [security/evidence/tls-validation-2026-12-01.txt](security/evidence/tls-validation-2026-12-01.txt)):

| Check | Result |
|---|---|
| Delegation | `dig NS lab.todo.college @1.1.1.1` → the 4 Route 53 servers (`ns-*.awsdns-*`) |
| HTTP | `http://lab.todo.college/` → **301** → `https://lab.todo.college:443/` |
| HTTPS | `https://lab.todo.college/` → **200**, certificate chain verified (`ssl_verify_result=0`) |
| Certificate | `CN=lab.todo.college`, SAN `lab.todo.college`, issuer **Amazon RSA 2048 S25**, valid 2026-12-01 → 2027-06-17 (ACM renews automatically) |
| Protocols | TLS 1.3 by default, TLS 1.2 accepted, **TLS 1.1 rejected by the ALB** (`alert protocol version`) |
| Listeners | 443 HTTPS (`ELBSecurityPolicy-TLS13-1-2-2021-06`), 80 HTTP → redirect |
| End to end | signup → create todo → read back from MongoDB → cleanup over HTTPS: OK (pipeline and from outside AWS) |
| Terraform | `Plan: 3 to add` (certificate, validation record, validation); nothing else changed |
| Required items unchanged | `wizexercise.txt` = Raja, SA still cluster-admin [W6], bucket still publicly listable [W5], SSH still 0.0.0.0/0 [W3] |

### TLS architecture

```
Browser ──DNS──► lab.todo.college
                   │  GoDaddy (todo.college): 4 NS records "lab" ──► Route 53 public hosted zone lab.todo.college
                   │  Route 53: A (alias) lab.todo.college ──► ALB
                   ▼
   ALB :80  ── 301 redirect ──►  ALB :443  (ACM certificate for lab.todo.college,
                                            policy ELBSecurityPolicy-TLS13-1-2-2021-06: TLS 1.2/1.3 only)
                                   │ TLS terminates at the ALB
                                   ▼
                     Tasky pods :8080 (private subnets, HTTP inside the VPC: unchanged)
```

### Certificate configuration

| Item | Setting |
|---|---|
| Issuer | AWS Certificate Manager (public certificate, free, auto-renewed by ACM) |
| Name | `lab.todo.college` (single name; the ALB DNS name is not on the certificate) |
| Validation | DNS: Terraform writes ACM's CNAME into the Route 53 zone and waits for `ISSUED` (`environments/dev/tls.tf`) |
| Key / policy | RSA-2048, TLS 1.2 + 1.3 only on the listener |
| Where it's used | Ingress annotation `alb.ingress.kubernetes.io/certificate-arn`, filled in by `scripts/deploy-app.sh` |
| Gating | `scripts/preflight.sh` sets `enable_tls=true` **only** when public DNS shows the subdomain delegated to this account's zone, so ACM validation can't hang |

### What was added (minimum changes)

| File | Change |
|---|---|
| `bootstrap/main.tf` | Route 53 zone (`app_domain`), kept across teardown. Deploy role may list certificates/ALBs and change records **only in that zone** |
| `environments/dev/tls.tf` | ACM certificate + DNS validation (created/destroyed with the environment) |
| `kubernetes/ingress-tls.yaml` | HTTPS variant of `ingress.yaml`: listeners 80 + 443, certificate, `ssl-redirect: 443`. `ingress.yaml` itself is unchanged |
| `scripts/deploy-app.sh` | uses `ingress-tls.yaml` when a certificate is issued, then UPSERTs the Route 53 alias record to the ALB |
| `scripts/verify-deployment.sh` | checks `https://lab.todo.college` (certificate + hostname), the HTTP→HTTPS 301, and the end-to-end round trip |
| `scripts/teardown.sh` | deletes the alias record before the ALB (no dangling DNS) |
| workflows / `configure-github.sh` / `bootstrap.sh` | pass the GitHub variable `APP_DOMAIN` |

### Enabling it (once per AWS account)

```bash
# 1. hosted zone + deploy-role permissions + GitHub variable APP_DOMAIN (prints 4 name servers)
APP_DOMAIN=lab.todo.college scripts/bootstrap.sh
# 2. GoDaddy -> todo.college -> DNS -> Add 4 records: Type NS, Name "lab", Value = each name server
# 3. wait until public DNS shows them
dig +short NS lab.todo.college @1.1.1.1
# 4. deploy (approve infra-production; the app deploy follows automatically)
gh workflow run infra.yml -R raja-test96/technical-exercise -f action=apply
```

### Verifying

```bash
curl -sI http://lab.todo.college  | head -3       # 301 -> https://lab.todo.college:443/
curl -s -o /dev/null -w '%{http_code}\n' https://lab.todo.college/   # 200
openssl s_client -connect lab.todo.college:443 -servername lab.todo.college </dev/null 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates   # CN=lab.todo.college, issuer Amazon
```

In CloudLabs use another subdomain (e.g. `cloudlabs.todo.college`) so both accounts can run side by side.
Details, apex-vs-subdomain trade-offs, time and cost: [docs/tls.md](docs/tls.md).

## Security

- Intentional weaknesses and their detection: [security/security-findings.md](security/security-findings.md)
- Attack path: [security/threat-model.md](security/threat-model.md)
- How to fix each one: [security/remediation.md](security/remediation.md)
