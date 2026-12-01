# Security findings

Scope: the deployed lab. **W1–W6 are intentional** (required by the exercise). **A1–A5** are
accidental application weaknesses inherited from upstream Tasky and left in place, documented here
and not deliberate. **Status** says what has actually been verified in this environment.
Nothing is claimed for Wiz: no Wiz tenant was available.

Legend: ✅ verified in AWS on 2026-11-28 (first deployment; raw output in [evidence/aws-validation-2026-11-28.txt](evidence/aws-validation-2026-11-28.txt)) and re-checked on the current deployment on 2026-12-01 ([final assessment](../docs/wiz-technical-exercise-final-assessment.md)) ·
✅ CI = verified in the pipeline / GitHub Security tab · ❌ = control did **not** detect it (a real gap)

## Summary

| ID | Resource | Weakness | Severity | Preventative control (verified) | Detective control (verified result) |
|---|---|---|---|---|---|
| W1 | MongoDB VM `wiz-exercise-mongodb` | Ubuntu 20.04.6, kernel 5.15.0-1084, OpenSSH 8.2p1 | High | — | ✅ Inspector: **306 CRITICAL / 1,778 HIGH / 1,269 MEDIUM** (2026-11-28); **306 / 1,791 / 1,278** on the current VM (2026-12-01). Kernel, OpenSSH CVE-2026-35414/35385 HIGH |
| W2 | MongoDB on the VM | MongoDB 4.4.29 (EOL), packages held | High | — | ❌ Inspector: 0 findings on `mongodb-org` (third-party apt repo not mapped). Only CI/manual (`mongod --version`) shows it |
| W3 | SG `wiz-exercise-mongodb-sg` | SSH 22/tcp from `0.0.0.0/0` | High | — | ✅ Config `restricted-ssh` NON_COMPLIANT (sg-078b…), ✅ Security Hub **EC2.18** HIGH, ✅ CI Trivy AWS-0107, ❌ Checkov missed it |
| W4 | role `wiz-exercise-mongodb-role` | `ec2:*` + `iam:PassRole *` | Critical | ✅ **Permissions boundary**: c5.4xlarge, non-IMDSv2, other region, `iam:CreateUser` → *explicit deny in a permissions boundary*; t3.micro still allowed | ✅ Config `iam-policy-no-statements-with-full-access` NON_COMPLIANT, ✅ CloudTrail records each denied call by the instance role, ✅ alarms `UnauthorizedAPICalls` + `AuditTamperAttempts` → ALARM, ✅ CI Checkov CKV_AWS_107/109/110/111/356 |
| W5 | bucket `wiz-exercise-mongo-backups-<acct>` | Public read + list | Critical | partial: TLS-only (plain HTTP → 403) | ✅ **GuardDuty `Policy:S3/BucketAnonymousAccessGranted` (8.0)**, ✅ Config 2 S3 rules NON_COMPLIANT, ✅ Security Hub **S3.2 CRITICAL**, ✅ CloudTrail data events: ANONYMOUS `ListObjects`/`GetObject` with source IP |
| W6 | `ClusterRoleBinding tasky-cluster-admin` | App SA = cluster-admin, token mounted | Critical | partial: ✅ PSA baseline rejected a privileged pod in `tasky` | ✅ **EKS audit log** shows the SA listing `secrets` (kube-system), `clusterrolebindings`, `nodes` and getting `tasky-secrets` (all 200), ✅ CI Checkov CKV_K8S_38. ❌ GuardDuty raised no EKS finding for it |
| E1 | `wiz-exercise-eks` | Public API endpoint (accepted risk) | Medium | IAM + access entries | ✅ Config `eks-endpoint-no-public-access` NON_COMPLIANT, ✅ Security Hub **EKS.1** HIGH, ✅ CI Trivy AWS-0040/0041 |
| E2 | ALB | HTTP only | Medium | **Remediated as a bonus (2026-12-01):** HTTPS on `lab.todo.college`, ACM certificate, HTTP→301→HTTPS, TLS 1.2/1.3 only ([evidence](evidence/tls-validation-2026-12-01.txt)). Without `APP_DOMAIN` the deploy stays HTTP-only | ⏳ Security Hub ELB controls (still INSUFFICIENT_DATA at collection time) |
| E3 | MongoDB VM | Public IPv4 | Medium | — | ✅ Config `ec2-instance-no-public-ip` NON_COMPLIANT, ✅ Security Hub **EC2.9** HIGH |
| A1 | Tasky handlers | IDOR (`:userid` not checked against JWT; `GET /todo/:id` unauthenticated) | High | — | manual review ✅. CodeQL did not flag the IDOR itself |
| A2 | Tasky cookies | No `Secure`/`HttpOnly`/`SameSite` | Medium | — | ✅ CI CodeQL `go/cookie-secure-not-set`, `go/cookie-httponly-not-set` (16 alerts) |
| A3 | `database.go` (upstream) | Logged `MONGODB_URI` incl. password | High | **Fixed** ✅ | ✅ live pod log shows `mongodb://tasky:xxxxx@…` |
| A4 | `auth` (upstream) | Empty `SECRET_KEY` → forgeable JWTs | High | **Fixed** ✅ (fail fast) | ✅ container exits "SECRET_KEY must be set" |
| A5 | image/deps (upstream) | Go 1.19, Alpine 3.17.0 EOL, `dgrijalva/jwt-go` | High | **Fixed** ✅, CI gate | ✅ Trivy 2 CRIT/90 HIGH → 0; govulncheck 14 → 0; ✅ Inspector on the ECR image: 0 CRITICAL/HIGH/MEDIUM |
| T1 | Tasky controllers | CodeQL `go/sql-injection` (6 alerts) | — | — | **Triaged: likely false positive.** Filter values (`email`, `:userid`) are Go `string`s, so they can't carry `$` operators |

### Detection coverage at a glance
- **Strongest native signals:** AWS Config (every infrastructure weakness, with resource IDs), GuardDuty for the public bucket, EKS audit logs for the
  token abuse, and CloudTrail for both boundary denials and anonymous data access.
- **Gaps observed:** Inspector misses the EOL MongoDB from a third-party repo. (On 2026-11-28 it reported the EKS nodes as `UNMANAGED_EC2_INSTANCE`; on the 2026-12-01 deployment both nodes are covered: 2 CRITICAL / 17 HIGH / 8 MEDIUM each.)
  GuardDuty didn't flag the cluster-admin token use. Checkov missed open SSH. No single tool connects the findings into one attack path.
- **Unrelated finding:** GuardDuty `Policy:IAMUser/RootCredentialUsage` (2.0). The account's root user was used at 10:23 UTC on 2026-11-28, and again on 2026-12-01 (a console session polling notifications). That's not from this stack: sign out of root and enable root MFA.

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
  write IAM. Its explicit Deny on stopping CloudTrail, Config, GuardDuty or flow logs is a backstop: in the live test
  `stop-logging` was already denied because the role never had that permission ("no identity-based policy allows").
  The IAM, instance-type, IMDS and region tests hit the boundary's **explicit deny**.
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
