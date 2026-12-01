# Likely panel questions, with answers based on this implementation

Evidence references point to [security/evidence/aws-validation-2026-11-28.txt](../security/evidence/aws-validation-2026-11-28.txt)
and [docs/troubleshooting.md](troubleshooting.md).

## Architecture and design

**1. Walk me through a request from the browser to the database.**
The browser hits the internet-facing ALB in the public subnets. The ALB was created by the AWS Load Balancer Controller from our `Ingress`
(class `alb`, `target-type: ip`), so it forwards straight to the pod IPs (10.0.10.x / 10.0.12.x, in the private subnets) with no NodePort hop. Gin
serves the page; API calls hit MongoDB at `<vm-private-ip>:27017` (10.0.0.252 in the current deployment) using `MONGODB_URI`, which is injected from the
`tasky-secrets` Secret. The MongoDB security group only admits 27017 from the EKS cluster security group. I proved that from both sides:
it is blocked from the internet and open from a pod.

**2. Why is the database VM in a public subnet? Isn't that wrong?**
Yes, in production it would be. The exercise diagram places it there, and together with SSH open to the internet it makes up the attack path. Remediation:
private subnet, no public IP, SSM Session Manager instead of SSH. The SSM agent and its IAM permissions are already in place, so closing
port 22 doesn't remove admin access.

**3. Why EKS managed node groups and not Fargate or Auto Mode?**
I wanted full visibility of nodes and add-ons for the demo, and Fargate can't run the DaemonSets that GuardDuty runtime monitoring needs. Auto Mode
would hide the LB controller and node configuration I want to explain. Trade-off: I patch the AMI (AL2023) through node group updates.

**4. How do pods reach the internet and ECR when nodes are in private subnets?**
Through a single NAT gateway in public-a. I also added a free S3 gateway endpoint, so ECR layer downloads and backup uploads bypass the NAT. One NAT
gateway is a cost trade-off (single-AZ dependency); production would use one per AZ.

**5. Why the AWS Load Balancer Controller with Pod Identity instead of IRSA?**
Pod Identity needs no OIDC provider and no per-role trust-policy JSON. The association is one Terraform resource. Because nodes enforce IMDSv2
with hop limit 1, pods can't read instance metadata, so the controller can't auto-discover region or VPC. I pass both explicitly in Helm.
That one setting blocks a classic credential-theft path (pod → node role) and causes a classic setup bug.

**6. How are secrets handled end to end?**
Terraform generates the passwords and JWT key (`random_password`) and stores them in Secrets Manager under a customer-managed KMS key. The VM reads its secret
at boot, so passwords never appear in EC2 user-data (anyone with `DescribeInstanceAttribute` can read user-data). The app pipeline copies the app
secret into a Kubernetes Secret, which EKS envelope-encrypts with KMS. The app logs the URI with the password redacted. That was a real bug in
the upstream code, which printed the password to stdout.
Weak spots I'd fix next: secrets also live in Terraform state (private, encrypted, versioned bucket), and there's no rotation yet.

## Kubernetes

**7. Show that the app has cluster-admin. Why is that dangerous?**
`kubectl auth can-i '*' '*' --as=system:serviceaccount:tasky:tasky` returns `yes`. The token is auto-mounted, and from inside the pod I used it to list
kube-system secrets, read all 74 ClusterRoleBindings and decode `MONGODB_URI` from `tasky-secrets`. Any RCE, SSRF-to-file-read or
malicious dependency in a public web app becomes cluster takeover. Fix: delete the binding and set `automountServiceAccountToken: false`. Tasky
never calls the Kubernetes API.

**8. How did you get `wizexercise.txt` into the image and prove it's there?**
A `RUN printf … > /app/wizexercise.txt` step in the final Dockerfile stage, so it's in an image layer, with name, commit and build date passed as build args.
I verified it three ways: `docker run --entrypoint cat` on the built image in CI, the `verify-deployment.sh` step in the pipeline, and live with
`kubectl -n tasky exec deploy/tasky -- cat /app/wizexercise.txt`. I chose Alpine over distroless partly because the exercise requires showing the file
with `kubectl exec`, and distroless has no `cat`.

**9. How is MongoDB configured "via an environment variable in Kubernetes"?**
`env.MONGODB_URI.valueFrom.secretKeyRef` → `tasky-secrets/MONGODB_URI`. It's an environment variable as required, but backed by a Secret because it contains a
password. Checkov flags "secrets as env vars" (CKV_K8S_35). I accepted that with a documented skip, because the exercise mandates env.

**10. What does Pod Security Admission give you here?**
The `tasky` namespace enforces `baseline` and warns and audits `restricted`. A privileged pod was rejected live:
`violates PodSecurity "baseline:latest": privileged`. It doesn't neutralise cluster-admin, because an attacker can create pods in other namespaces.
That's why the real fix is removing the binding, or an admission policy (Kyverno/Gatekeeper) that forbids binding app service accounts to `cluster-admin`.

**11. A pod is in CrashLoopBackOff. How do you troubleshoot?**
`kubectl -n tasky describe pod`, `logs --previous`, then `get events`. For this app specifically: `SECRET_KEY must be set` means the secret isn't synced;
`error parsing uri` means a bad `MONGODB_URI`. If pods are Running but logins hang, test `nc -z <vm-private-ip> 27017` from a pod. Then the SG (it must reference
the cluster SG), then `systemctl status mongod` on the VM. Full runbook in troubleshooting.md.

**12. The Ingress has no ADDRESS. What do you check?**
Controller logs first (`kubectl -n kube-system logs deploy/aws-load-balancer-controller`). The usual causes are a missing Pod Identity association
(AccessDenied), subnets not tagged `kubernetes.io/role/elb=1`, or the controller unable to resolve region or VPC because of IMDS hop limit 1.

## AWS and IAM security

**13. The VM role has `ec2:*`. What could an attacker do, and what stops them?**
With a shell on the VM they read the role's temporary credentials from IMDS. They could then launch instances, snapshot and share volumes, open security groups,
and `PassRole` any existing instance profile. The permissions boundary is my preventative control. It keeps the required capability (I showed `t3.micro`
→ `DryRunOperation`, i.e. allowed) but blocks the expensive and persistent moves: `c5.4xlarge`, non-IMDSv2 instances, other regions and
`iam:CreateUser` all returned **"explicit deny in a permissions boundary"**. Effective permissions are the identity policy intersected with the boundary.

**14. Your `cloudtrail stop-logging` test was denied. Was that the boundary?**
No, and I'm careful to say so. The denial said *"no identity-based policy allows"*, because the role never had CloudTrail rights. The boundary's
audit-tamper Deny is the backstop for when someone later attaches a broader policy to the role. The IAM tests, by contrast, did hit the explicit boundary deny.

**15. What's the difference between your preventative and detective controls?**
Preventative controls stop the action: the permissions boundary, PSA baseline, EBS encryption by default, ECR immutable tags, S3 TLS-only bucket policies
(a plain-HTTP read returned 403), branch protection, and the CI gates (Checkov, Trivy, govulncheck block the deploy). Detective controls record and
alert after the fact: CloudTrail (plus data events on the backup bucket), EKS audit logs, AWS Config rules, GuardDuty, Inspector, Security Hub, VPC flow
logs and CloudWatch metric-filter alarms. Detective controls also cover what I can't prevent because the exercise requires it, such as the public bucket.

**16. How would you prevent the public bucket org-wide?**
Account-level S3 Block Public Access, plus an SCP denying `s3:PutBucketPolicy` / `PutBucketPublicAccessBlock` changes outside a break-glass role, plus a
Config rule with auto-remediation. I couldn't do this here, because account-level BPA would break the exercise requirement. That's exactly why the detective
side (Config rules and CloudTrail data events showing anonymous `GetObject`) matters.

**17. Why is a public backup worse than a public bucket of static files?**
I downloaded the latest backup anonymously (HTTP 200) and found user emails and bcrypt hashes (`$2a$14$…`) in it. bcrypt cost 14 slows cracking but
doesn't stop it for weak passwords, and the emails alone enable phishing and credential stuffing. That's a full data breach with zero exploitation, and the bucket name
is guessable (`<project>-mongo-backups-<account-id>`).

**18. How do you know who downloaded the backups?**
I enabled CloudTrail **data events** scoped to that bucket's objects, so every anonymous `GetObject` is logged with source IP and user agent, and it's
queryable in CloudWatch Logs. Without data events, S3 reads are invisible to CloudTrail management events.

## CI/CD and supply chain

**19. How do the pipelines authenticate to AWS?**
GitHub OIDC to STS, with no stored keys. Three roles, each trusted for one specific subject:
- plan: PRs and main, ReadOnlyAccess plus state access
- apply: only the `infra-production` environment, which needs a reviewer's approval
- app deploy: only `app-production`, with push rights on one ECR repo, describe on one cluster and read on one secret

A real issue I hit: this repo uses GitHub's **immutable subject** format (`repo:owner@<id>/repo@<id>:...`), so my name-based trust failed. I fixed it
to use the numeric IDs, which also protects against repo-rename or re-creation hijacking.

**20. What stops a malicious PR from deploying infrastructure?**
PRs can only assume the read-only plan role. The apply role trusts only the `infra-production` environment, which is restricted to `main` and needs a
required reviewer. Branch protection requires 1 review plus 5 green checks and blocks force-pushes. Fork PRs don't get OIDC tokens at all.
Actions are pinned to full commit SHAs and scanners by image digest, so a hijacked tag (the tj-actions incident of 2025) can't change what runs.

**21. Your CI found something your local build didn't. What was it?**
The first CI run failed govulncheck with **38 stdlib vulnerabilities**. `setup-go` read `go 1.26.0` from go.mod, while the image builds with Go 1.27, so CI
was testing a different, vulnerable toolchain from the one that ships. I pinned the same Go version in all workflows. It's a nice example of the gate catching drift.

**22. Why both Checkov and Trivy for IaC?**
Different engines, different blind spots. Checkov missed SSH open to `0.0.0.0/0`, because the rule uses `for_each` over a variable. Trivy config caught it (AWS-0107).
Neither flagged the cluster-admin ClusterRoleBinding itself. Checkov is the blocking gate; Trivy reports to the Security tab.

**23. How do you handle findings you intentionally accept?**
Every intentional weakness and accepted risk is suppressed **inline** next to the resource (`#checkov:skip=CKV_AWS_54:INTENTIONAL [W5] ...`), so
each exception is visible in code review. Only global cost trade-offs live in `.checkov.yaml`. The gate fails on anything new. I deliberately avoided
`soft_fail`, which would make the gate meaningless.

**24. What did scanning do to the application image?**
The original upstream image had **2 CRITICAL / 90 HIGH** findings (Alpine 3.17.0 EOL, Go 1.19, `dgrijalva/jwt-go`) and 14 reachable vulnerabilities in govulncheck.
After upgrading the base images and dependencies, both report 0. The pipeline also produces a CycloneDX SBOM, and the deploy job pushes the exact image bytes
that were scanned (saved as an artifact), never a rebuild.

## Terraform

**25. How is state managed?**
An S3 backend with native lockfile locking (Terraform ≥ 1.10, no DynamoDB). The bucket is versioned, KMS-encrypted and TLS-only, created by a separate
bootstrap stack. The bucket name is passed with `-backend-config`, so the account ID isn't committed.

**26. A Terraform bug you hit on the first real plan?**
`for_each = toset([eks_cluster_sg_id])`. The SG ID is unknown until apply, so Terraform can't compute the keys ("Invalid for_each argument").
I switched to `count = length(list)`, because the length is known at plan time.

**27. Why does `terraform destroy` need a script?**
The ALB and its security groups are created by the LB controller, not Terraform. Destroying the cluster first orphans them and VPC deletion hangs.
`teardown.sh` deletes the Ingress, waits for the ALB to disappear, then runs `terraform destroy`.

## Operations and trade-offs

**28. Something that broke on the real deploy that tests didn't catch?**
The MongoDB bootstrap: first boot's own apt jobs held the dpkg lock, and `apt-get` failed under `set -e`. My container test couldn't reproduce it
(containers don't run boot-time apt). Fix: `DPkg::Lock::Timeout=900`. Lesson: offline tests prove the logic; only a real boot proves the boot sequence.

**29. If you had another week?**
Remove the intentional weaknesses (see remediation.md). Network policies (VPC CNI) so tasky can only reach DNS and MongoDB. External Secrets plus rotation.
HTTPS with ACM and WAF on the ALB. Self-hosted runners and a private-only EKS endpoint. Kyverno policies. Fix the app's IDOR and cookie flags.

**30. How would a CNAPP like Wiz add value over the native tools you used?**
Native tools gave me separate findings: a Config rule for SSH, Inspector CVEs for the VM, an IAM policy check for `ec2:*`, Config for the public bucket,
and EKS audit logs for the SA token. What they don't do is **connect** them: an internet-exposed VM with EOL software, an admin-like role, holding
sensitive data that's also in a public bucket. That's one toxic combination, and one prioritised attack path. Agentless graph-based correlation
across cloud, Kubernetes, identity and data is that missing layer. I didn't have a Wiz tenant, so I'm not claiming specific Wiz findings.

## Additions after the second deployment (2026-12-01)

**31. Why add HTTPS when the brief didn't ask for it, and doesn't it hide a finding?**
It fixes finding E2 (HTTP-only ALB) as a bonus, and it changes nothing the brief requires: W1–W6 are still there. It's
also fail-safe: TLS only turns on when preflight sees the `lab.todo.college` delegation in public DNS. Without a domain the
same pipeline deploys HTTP-only, exactly as described in the brief. The pieces:
- a Route 53 zone (in the bootstrap stack, so GoDaddy is updated once per account)
- an ACM certificate with DNS validation and automatic renewal
- `ingress-tls.yaml` with 443, a 301 redirect and a TLS 1.2/1.3 policy
- an alias record written by the deploy job and removed first on teardown

TLS ends at the ALB, so traffic inside the VPC is HTTP. There's no HSTS or WAF yet.

**32. Your alarm is red. What triggered it?**
Before the fix, the honest answer was "us". Log delivery into the KMS-encrypted log groups calls `kms:GenerateDataKey` with
the delivering role's credentials: the flow-logs role, the CloudTrail→CloudWatch role and the EKS service-linked role.
Nothing allowed that, so CloudTrail logged an AccessDenied about every 5 minutes and `UnauthorizedAPICalls` stayed in
ALARM. The logs still arrived. I found it in my own audit and added a narrow key-policy statement. The lesson: a detective
control has to be tuned against your own baseline, or the alerts stop meaning anything.

**33. How would you move this to another account, e.g. CloudLabs?**
1. `aws configure` with the new keys.
2. `APP_DOMAIN=cloudlabs.todo.college scripts/bootstrap.sh`. It keeps the local state per account, reuses an existing GitHub OIDC provider and rewrites the repo variables.
3. Add 4 NS records at GoDaddy.
4. Run the `infra` workflow and approve it. The app deploy follows by itself.

Preflight handles what differs between accounts: an existing Config recorder, GuardDuty or Security Hub, and account-level
S3 Block Public Access, which fails fast with the fix.
