# Security findings

Scope: the deployed lab. **W1–W6 are intentional** (required by the exercise). **A1–A5** are
accidental application weaknesses inherited from upstream Tasky and left in place, documented here
and not deliberate. **Status** says what has actually been verified in this environment.
Nothing is claimed for Wiz: no Wiz tenant was available.

Legend for "Detected by": ✅ verified in this repo/environment · ⏳ configured, to be verified after deploy

## Summary

| ID | Resource | Weakness | Severity | Preventative control | Detective control(s) |
|---|---|---|---|---|---|
| W1 | `aws_instance.mongodb` | Ubuntu 20.04 (standard support ended May 2025) | High | — | Inspector v2 EC2 ⏳ |
| W2 | MongoDB on the VM | MongoDB 4.4.29 (EOL Feb 2024), `apt-mark hold` | High | — | Inspector v2 ⏳ |
| W3 | `aws_security_group.mongodb` | SSH 22/tcp from `0.0.0.0/0` | High | — | Trivy config AWS-0107 ✅, Config `restricted-ssh` ⏳, Security Hub EC2.13 ⏳, VPC flow logs ⏳ |
| W4 | `aws_iam_role.mongodb` + policy `…-intentionally-overpermissive` | `ec2:*` + `iam:PassRole *` on the instance profile | Critical | **Permissions boundary** (caps instance types/region, blocks IAM writes and audit tampering) ⏳ | Checkov CKV_AWS_107/109/110/111/356 ✅, Config `iam-policy-no-statements-with-full-access` ⏳, GuardDuty (instance creds used off-instance) ⏳ |
| W5 | `aws_s3_bucket` mongo-backups | Public `GetObject` + `ListBucket`; BPA relaxed | Critical | S3 TLS-only policy (partial) | Checkov CKV_AWS_54/56, CKV2_AWS_6 ✅, Trivy AWS-0087/0093 ✅, Config `s3-bucket-public-read-prohibited` and `s3-bucket-level-public-access-prohibited` ⏳, CloudTrail data events + alarm `S3PolicyOrPABChanges` ⏳ |
| W6 | `ClusterRoleBinding tasky-cluster-admin` | App ServiceAccount = `cluster-admin`, token auto-mounted | Critical | PSA `baseline` stops privileged pods in `tasky` ⏳ | Checkov CKV_K8S_38 ✅, EKS audit logs ⏳, GuardDuty EKS audit-log findings ⏳ |
| E1 | `aws_eks_cluster` | Public API endpoint `0.0.0.0/0` (accepted risk) | Medium | IAM auth + access entries | Checkov CKV_AWS_38/39 ✅, Trivy AWS-0040/0041 ✅, Config `eks-endpoint-no-public-access` ⏳ |
| E2 | ALB `tasky` | HTTP only (no domain/ACM) | Medium | — | Security Hub ELB controls ⏳ |
| E3 | MongoDB VM | Public IP in a public subnet | Medium | — | Checkov CKV_AWS_88 ✅, Config `ec2-instance-no-public-ip` ⏳ |
| A1 | Tasky handlers | IDOR: `:userid` not checked against the JWT; `GET /todo/:id` unauthenticated | High | — | CodeQL (may or may not flag) ⏳, manual review ✅ |
| A2 | Tasky cookies | No `HttpOnly`/`Secure`/`SameSite` | Medium | — | manual review ✅ |
| A3 | `database.go` (upstream) | Logged full `MONGODB_URI` incl. password | High | **Fixed** (redacted) ✅ | unit test `TestRedactURIHidesPassword` ✅ |
| A4 | `auth` (upstream) | Empty `SECRET_KEY` → forgeable JWTs | High | **Fixed** (fail fast) ✅ | verified: container exits "SECRET_KEY must be set" ✅ |
| A5 | image/deps (upstream) | Go 1.19, Alpine 3.17.0, `dgrijalva/jwt-go` | High | **Fixed**: CI gate blocks fixable HIGH/CRITICAL ✅ | Trivy 2 CRIT/90 HIGH → 0 ✅; govulncheck 14 → 0 ✅ ([evidence](evidence/scan-baseline.md)) |

## Detail per intentional weakness

### W1/W2 — Outdated OS and database
- **Why insecure:** no more security patches. MongoDB 4.4 has published CVEs fixed only in 5.0+ / 6.0+.
  The `apt-mark hold` stops even the 4.4 line from updating.
- **Attack scenario:** an attacker who reaches 27017 (via a pod, see W6, or a future SG mistake) uses a
  known server bug. Old OpenSSH/kernel packages add local privilege escalation once on the box (W3).
- **Business impact:** database compromise means all user records and todos are exposed. A host foothold leads on to W4.
- **Detection:** Inspector v2 EC2 scanning (SSM agent present, `AmazonSSMManagedInstanceCore`) lists the
  package CVEs. Security Hub aggregates them.
- **Remediation:** see [remediation.md](remediation.md#w1w2).

### W3 — SSH open to the internet
- **Why insecure:** a global attack surface. Bots start brute-forcing within minutes (visible in VPC flow logs).
  The VM is key-only, which reduces the risk but leaves it in place (0-days in an old OpenSSH, leaked keys).
- **Attack scenario:** compromised key or sshd vulnerability gives a shell on the DB host. From there: read data
  directly (W2), steal instance-role credentials from IMDSv2 (W4), download all backups (W5).
- **Detection:** Config `restricted-ssh` (NON_COMPLIANT), Security Hub `EC2.13`, Trivy AWS-0107 in CI, flow logs.

### W4 — Over-permissive instance role (`ec2:*`, `iam:PassRole *`)
- **Why insecure:** anyone with code execution on the VM can read the role's temporary credentials from IMDS.
  They can then create, modify and delete any EC2 resource in the account, and launch instances with *any*
  existing instance profile (`PassRole *`), such as the EKS node role, which is a privilege-escalation path.
- **Attack scenario:** SSH foothold → `aws ec2 run-instances` (crypto-mining), `create-snapshot` /
  `modify-snapshot-attribute` to exfiltrate EBS volumes, `authorize-security-group-ingress` to open 27017
  to the world, `terminate-instances` (ransom or destruction).
- **Preventative control (implemented):** permissions boundary `wiz-exercise-workload-boundary`. The VM can still
  create VMs, as required, but only t3.micro/small/medium, only in us-east-1, only with IMDSv2. It cannot
  write IAM, and cannot stop CloudTrail, Config, GuardDuty or flow logs.
- **Detection:** Config `iam-policy-no-statements-with-full-access`, CloudTrail (`RunInstances` from the
  instance role), alarm `UnauthorizedAPICalls` when the boundary denies, GuardDuty
  `UnauthorizedAccess:IAMUser/InstanceCredentialExfiltration.OutsideAWS` if the credentials are used elsewhere.

### W5 — Public backup bucket
- **Why insecure:** anyone can list and download full database dumps, including user emails and bcrypt password
  hashes (offline cracking) and all todo content, with no authentication.
- **Attack scenario:** `curl https://<bucket>.s3.amazonaws.com/?list-type=2` → `curl …/backups/mongodb-<ts>.archive.gz`
  → `mongorestore` locally. The bucket name is easy to guess (`<project>-mongo-backups-<account-id>`).
- **Detection:** Config S3 rules (NON_COMPLIANT), Security Hub `S3.2/S3.3/S3.8`, CloudTrail **data events**
  show every anonymous `GetObject` (source IP, user agent). The `S3PolicyOrPABChanges` alarm fires on policy changes.

### W6 — Application has cluster-admin
- **Why insecure:** the ServiceAccount token is mounted in every Tasky pod. Any RCE, SSRF-to-file-read or
  dependency compromise in the web app gives full control of the cluster.
- **Attack scenario:** `cat /var/run/secrets/kubernetes.io/serviceaccount/token` → call the API server →
  `kubectl get secret tasky-secrets -o yaml` (Mongo password + JWT key) → schedule a pod on any node (PSA blocks
  privileged pods only in `tasky`, not in other namespaces) → persistence via new ClusterRoleBindings.
- **Detection:** EKS audit logs (CloudWatch) record every API call by `system:serviceaccount:tasky:tasky`.
  GuardDuty EKS protection analyses them. Checkov `CKV_K8S_38` in CI. `kubectl auth can-i --list --as=…`.

## Mapping: resources → identities → findings

| AWS / K8s resource | Identity / permission | Finding(s) | Leads to |
|---|---|---|---|
| ALB (public) | — | E2 | Tasky pods |
| Tasky pod (image `tasky:<sha>`) | SA `tasky` → `cluster-admin` | W6, A1, A2 | all K8s Secrets, every namespace |
| K8s Secret `tasky-secrets` | readable by `cluster-admin` | (consequence of W6) | MongoDB app credentials |
| MongoDB VM (public IP, SSH) | instance profile → `ec2:*`, `iam:PassRole *` | W1, W2, W3, W4, E3 | EC2 account-wide; any instance profile |
| S3 mongo-backups | `Principal: *` read/list | W5 | full DB contents |
| EKS API (public) | IAM + access entries | E1 | — |
