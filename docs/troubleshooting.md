# Troubleshooting

Real issues hit while building this lab, with how each was diagnosed and fixed, followed by a general runbook.

## Issues encountered during the build

### 1. `apt-get update`: "The repository 'https://repo.mongodb.org/... focal/mongodb-org/4.4 InRelease' is not signed"
- **Symptom:** the MongoDB bootstrap test failed at the first `apt-get update` after adding the repo.
- **Diagnosis:** downloaded `Release`/`Release.gpg` by hand. `gpgv` against `server-4.4.asc` reported a
  *Good signature* (key valid until 2027), so the repo was fine. The script set `umask 027`, which made the
  keyring `0640 root:root`. apt verifies signatures as the unprivileged `_apt` user, which could not read
  the key.
- **Fix:** `umask 022` in `install-mongodb.sh`. Sensitive files get explicit modes instead (mktemp `600`,
  backup dir `700`).

### 2. `go vet` failed the test stage: "the cancel function is not used on all paths (possible context leak)"
- **Cause:** upstream `todoController.go` called `defer cancel()` after early `return`s.
- **Fix:** `defer cancel()` directly after `context.WithTimeout`. This was a real resource leak, not just lint noise.

### 3. `go vet` structtag warnings on `models/models.go`
- **Cause:** upstream struct tags separate keys with tabs. Go's tag parser then ignores the `bson:` part, so
  MongoDB stores `name`/`status`/`userid`, and `ClearAll` relies on that (`bson.M{"userid": ...}`).
- **Decision:** don't "fix" it, because that would silently change the stored schema. Run `go vet -structtag=false`.

### 4. Local Docker: "Operation not permitted" executing any binary created inside a running container
- **Symptom:** `go install govulncheck` then running it, or even `cp /bin/busybox /tmp/bb && /tmp/bb`, failed.
  Binaries shipped in image layers ran fine.
- **Cause:** a host security policy on the workstation blocks execution of files written to a container's
  writable layer. This is the same idea as runtime drift prevention.
- **Workaround:** put tools and tests into image build layers (`docker build --target test`, a tools image
  for govulncheck). CI runners are unaffected.

### 5. govulncheck still reported GO-2026-5676 after upgrading direct dependencies
- **Cause:** gin 1.12 pulls in `quic-go` transitively. govulncheck reports only vulnerabilities reachable
  from our code, so it surfaced this one.
- **Fix:** `go get github.com/quic-go/quic-go@latest`. govulncheck now reports 0.

### 6. Checkov missed open SSH and the cluster-admin binding
- The SSH rule uses `aws_vpc_security_group_ingress_rule` with `for_each` over a variable, and Checkov
  didn't resolve it. Trivy `config` flagged it (AWS-0107). Both scanners run in the pipeline for this reason.

### 7. Required status checks would block PRs
- Path-filtered workflows never report on PRs that don't touch those paths, so required checks stay
  pending forever. PR triggers therefore have no path filter. Only `push` to main is path-filtered.

### 8. First CI run: govulncheck failed with 38 stdlib vulnerabilities (Go 1.26.0)
- **Cause:** `setup-go` with `go-version-file: go.mod` installed exactly the `go 1.26.0` directive, while the
  image builds with `golang:1.27-alpine`. CI was testing a different, vulnerable toolchain (net/url,
  crypto/x509, html/template; fixed in 1.26.1).
- **Fix:** pin `go-version: "1.27"` + `check-latest` in all workflows, matching the Dockerfile. The gate did
  its job: it caught toolchain drift between CI and the shipped artifact.

### 9. First CI run: Trivy config "multiple targets cannot be specified"; `hashFiles()` failed on SARIF files
- Trivy accepts one target, so the whole repo is scanned as `.`.
- Scanner containers run as root, so their output files were owned by root and the runner's `hashFiles()`
  could not read them. A `sudo chown -R` step runs before the SARIF uploads.

### 10. `terraform plan`: "Invalid for_each argument" on the MongoDB SG rule
- `for_each = toset([eks_cluster_sg_id])`: the SG ID is unknown until apply, so Terraform can't build the keys.
- **Fix:** `count = length(list)`. The length is known at plan time.

### 11. Pipeline: "Not authorized to perform sts:AssumeRoleWithWebIdentity" (OIDC)
- **Diagnosis:** `gh api repos/<owner>/<repo>/actions/oidc/customization/sub` returned
  `use_immutable_subject: true`, with prefix `repo:raja-test96@235037324/technical-exercise@1475413624`.
  GitHub's immutable subject claims embed the numeric owner and repo IDs, but the trust policy expected
  `repo:raja-test96/technical-exercise:...`.
- **Fix:** the bootstrap builds the `sub` from `github_owner_id` / `github_repo_id`. This is more secure:
  a renamed, or deleted-and-recreated, repo with the same name can no longer assume the roles.

### 12. First real deploy: MongoDB bootstrap failed with "Could not get lock /var/lib/dpkg/lock-frontend"
- **Symptom:** after `terraform apply`, `mongod: command not found`. `/var/log/mongo-bootstrap.log` ended at
  `Unable to acquire the dpkg frontend lock ... held by process 1849 (dpkg)`.
- **Cause:** on first boot Ubuntu's own apt jobs (cloud-init / unattended-upgrades) hold the dpkg lock while
  user-data runs. The container test could not reproduce it, because containers don't run boot-time apt jobs.
- **Fix:** every apt call goes through `apt-get -o DPkg::Lock::Timeout=900` (apt ≥ 1.9.11; focal ships 2.0).
  The live VM was recovered by copying the fixed script and running `/usr/local/sbin/mongo-bootstrap.sh`
  (idempotent, done-marker based). Bootstrap finished in about 1 min with MongoDB 4.4.29, and the first backup landed in S3.
- **Lesson:** offline tests prove the logic. Only a real boot proves the boot sequence.

### 13. Teardown failed: "waiting for delete AWS Inspector Enabler … timeout (5m0s)"
- **Symptom:** the `destroy` run removed 119 resources, then failed on `aws_inspector2_enabler`.
  `batch-get-account-status` showed EC2 scanning still `DISABLING`.
- **Cause:** turning Inspector off takes longer than the AWS provider's 5-minute default.
- **Fix:** `timeouts { create = "15m", delete = "20m" }` on the enabler. Inspector finished disabling on its own;
  nothing billable was left behind.

### 14. TLS stayed off although the subdomain was delegated
- **Symptom:** preflight printed `TLS off: no Route 53 zone for lab.todo.college`, but the zone existed and
  `dig NS` returned its name servers.
- **Diagnosis:** ran the same query by hand. `HostedZones[?Name=='lab.todo.college.' && !Config.PrivateZone]`
  returned `None`; without the `!Config.PrivateZone` part it returned the zone.
- **Fix:** compare explicitly, `Config.PrivateZone==\`false\``. The HTTP fallback did its job in the meantime:
  the app deployed over HTTP with a clear log line instead of failing.

### 15. `UnauthorizedAPICalls` alarm permanently in ALARM
- **Symptom:** the alarm never returned to OK, even with nobody using the account.
- **Diagnosis:** the metric filter matched `kms:GenerateDataKey` **AccessDenied** about every 5 minutes, from
  `wiz-exercise-vpc-flow-logs`, `wiz-exercise-cloudtrail-to-cwl` and `AWSServiceRoleForAmazonEKS`
  (`invokedBy` = the log-delivery service). Log delivery into the KMS-encrypted log groups calls KMS with the
  delivering role's own credentials, and nothing allowed that. Logs still arrived, but a permanently red alarm
  hides real events.
- **Fix:** a key-policy statement `LogDeliveryRoles` (`kms:GenerateDataKey*` only, matched by
  `aws:PrincipalArn` + `aws:PrincipalAccount`, so it's valid in a fresh account before the EKS service-linked role exists).
- **Verified:** after the apply (2026-12-01 18:44 UTC) CloudTrail shows 0 AccessDenied events of any kind, and the
  alarm returned to OK at 18:58 UTC and stayed there.
- **Lesson:** an alarm that's always on is worse than no alarm. Tune detective controls against your own baseline.

## Runbook

| Symptom | Check | Likely cause / fix |
|---|---|---|
| Ingress has no ADDRESS | `kubectl -n kube-system logs deploy/aws-load-balancer-controller` | Pod Identity association missing; subnets missing `kubernetes.io/role/elb`; controller can't reach IMDS (region/vpcId must be set, hop limit 1) |
| ALB returns 502/503 | `kubectl -n tasky get endpoints tasky`; target group health in the console | Pods not Ready (readiness probe `/`), or the SG doesn't allow ALB → pod (the controller manages this) |
| Pods `CrashLoopBackOff` | `kubectl -n tasky logs deploy/tasky --previous` | `SECRET_KEY must be set` → secret not synced (`scripts/deploy-app.sh`); `error parsing uri` → bad `MONGODB_URI` |
| App loads, login spins/500 | `kubectl -n tasky logs deploy/tasky`; from a pod: `nc -zv <vm-ip> 27017` | SG rule missing (must reference the **cluster** SG); mongod down: `sudo systemctl status mongod` |
| `Authentication failed` in app logs | `mongo -u tasky -p … --authenticationDatabase admin` on the VM | Secret rotated without recreating the user; rerun `deploy-app.sh` to resync |
| Bootstrap didn't finish | `sudo tail -100 /var/log/mongo-bootstrap.log`; `cloud-init status --long` | apt repo / network errors; rerun with `sudo rm /var/lib/mongo-bootstrap.done && sudo /usr/local/sbin/mongo-bootstrap.sh` |
| No backups in S3 | `systemctl list-timers mongo-backup*`; `journalctl -u mongo-backup -n 50` | IAM (`s3:PutObject` on `backups/*`), secret read, mongod auth |
| `kubectl`: "the server has asked for the client to provide credentials" | `aws sts get-caller-identity`; `aws eks list-access-entries --cluster-name wiz-exercise-eks` | Your principal has no access entry. Add it to `cluster_admin_principal_arns` |
| Pipeline `Not authorized to perform sts:AssumeRoleWithWebIdentity` | role trust policy `sub` | Job not running in the expected environment/branch, or repo renamed |
| `terraform destroy` hangs on VPC/subnets | `aws elbv2 describe-load-balancers` | ALB or SGs created by the LB controller still exist. Always use `scripts/teardown.sh` (deletes the Ingress first) |
| `terraform apply` errors creating Config recorder / GuardDuty detector / Security Hub | — | Already enabled in the account. Set `enable_config` / `enable_guardduty` / `enable_securityhub = false` |
