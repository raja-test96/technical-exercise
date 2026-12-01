# Presentation plan: 45 minutes (slides + live demo)

Audience: 2–3 Wiz panelists (cloud security, DevOps). Format: about 20 min slides and about 25 min live, with questions throughout.
Deck: [presentation/technical-exercise-v4.pptx](presentation/technical-exercise-v4.pptx) (17 slides incl. a bonus HTTPS slide, speaker notes). Live commands are in [demo-guide.md](demo-guide.md). Likely questions are in [interview-qa.md](interview-qa.md).

| # | Min | Section | Slide content | Live |
|---|---|---|---|---|
| 1 | 2 | Intro and objectives | Who I am. What the exercise asked for: 2-tier app, intentional weaknesses, DevSecOps, native controls | — |
| 2 | 3 | Architecture | Diagram: ALB → EKS (private) → MongoDB VM (public) → S3 backups. Security services around it. Key decisions table | AWS console: VPC subnets/routes |
| 3 | 4 | IaC (Terraform) | Bootstrap vs environment, 6 own modules, remote state + lockfile, 120 resources, plan in CI via OIDC | GitHub: infra run with **approval gate** |
| 4 | 3 | App and container | Tasky changes (credential leak in logs, SECRET_KEY guard, context leaks). Image 2 CRIT/90 HIGH → 0. `wizexercise.txt` | `kubectl exec … cat /app/wizexercise.txt` |
| 5 | 6 | Kubernetes | Private nodes, access entries, KMS secrets, ALB ingress, PSA. W6 cluster-admin | `kubectl get nodes/pods/ingress`, `auth can-i`, env wiring, logs |
| 6 | 5 | MongoDB and backups | Ubuntu 20.04 + Mongo 4.4.29 held, auth on, 27017 only from EKS, systemd timer → S3 | Browser: add todo → SSH → query MongoDB → `list-timers` → S3 listing |
| 7 | 5 | CI/CD | Two pipelines + security workflow. Gates: Checkov, Trivy, govulncheck, CodeQL, gitleaks. OIDC roles, SHA pinning, scanned-bytes-are-pushed | GitHub Actions + Security tab + branch protection |
| 8 | 7 | Intentional weaknesses and attack paths | W1–W6 table, three attack paths, the "toxic combination" | Anonymous `curl` of the backup; token abuse from the pod |
| 9 | 5 | Native security controls | Preventative vs detective. Boundary demo results. Config/GuardDuty/Inspector/Security Hub/CloudTrail/EKS audit evidence | Boundary denials from the VM; Config rules; CloudTrail data event; EKS audit query |
| 10 | 3 | Challenges and lessons | 12 real issues (top 5: dpkg lock on first boot, immutable OIDC subject, CI toolchain drift, for_each unknown, scanner blind spots) | — |
| 11 | 2 | Recommendations | Remediation priorities, what I'd build next, where a CNAPP adds value | — |
| | **45** | | | |

## Live-demo checklist

**T-30 min**
- [ ] `aws sts get-caller-identity`: account `65465…` / `test-user`
- [ ] `kubectl get nodes` (2 Ready). `curl -s -o /dev/null -w '%{http_code}' http://$ALB/` returns 200
- [ ] SSH to the VM once (accept host key). `systemctl is-active mongod`
- [ ] Log in to the app in the browser (the JWT expires in 5 min, so log in again right before the demo)
- [ ] Tabs open: app, GitHub Actions (infra run with approval), Security tab, branch protection settings,
      console: VPC, EKS, Config rules, Security Hub, GuardDuty, Inspector, CloudWatch Logs Insights (EKS audit), CloudTrail
- [ ] Terminal font size up, `clear`, demo-guide.md open on a second screen

**Fallbacks**
- ALB slow or DNS issue: `kubectl -n tasky port-forward svc/tasky 8080:80`
- SSH blocked by venue network: SSM Session Manager (`aws ssm start-session --target <instance-id>`)
- Console slow: use the CLI commands in demo-guide.md §5; raw outputs are in security/evidence/

**After the interview**
- [ ] `scripts/teardown.sh` (or Actions → infra → destroy, with approval). About $8/day while running.
