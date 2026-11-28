# Remediation plan (what production would look like)

Ordered by risk reduction per unit of effort.

| # | Finding | Remediation | Terraform / K8s change |
|---|---|---|---|
| 1 | W5 public backups | Remove public statements, re-enable BPA, SSE-KMS, short-lived pre-signed URLs if sharing is needed, Object Lock for immutability | `module.backup_bucket.public_read = false` + KMS |
| 2 | W6 cluster-admin | Delete the ClusterRoleBinding. Tasky never calls the K8s API, so set `automountServiceAccountToken: false` | delete `tasky-cluster-admin`; deployment `automountServiceAccountToken: false` |
| 3 | W3 SSH | Close 22. Use **SSM Session Manager** (already installed and permitted), or EC2 Instance Connect Endpoint | `ssh_ingress_cidrs = []` |
| 4 | W4 role | Least privilege: only `secretsmanager:GetSecretValue` (one secret) + `s3:PutObject` (backups/). Drop the `ec2:*` policy. Keep the boundary as defence in depth | remove `aws_iam_policy.overly_permissive` |
| <a id="w1w2"></a>5 | W1/W2 outdated | Ubuntu 24.04 + MongoDB 8.0 (or Amazon DocumentDB / MongoDB Atlas). Remove `apt-mark hold`. Patch with SSM Patch Manager | `mongodb_version`, AMI filter |
| 6 | E3 public VM | Move the VM to a private subnet. It needs no inbound internet | `subnet_id = private`, `associate_public_ip_address = false` |
| 7 | E1 public EKS API | Private endpoint only, self-hosted runners in the VPC (or restrict `public_access_cidrs`) | `endpoint_public_access = false` |
| 8 | E2 HTTP | ACM cert + HTTPS listener + redirect, AWS WAF managed rules on the ALB | ingress annotations |
| 9 | A1/A2 app | Authorise `:userid` against the JWT subject. Add session checks to `GET /todo/:id`. Set cookie flags | app code |
| 10 | Secrets rotation | Secrets Manager rotation Lambda that also rotates MongoDB users; External Secrets Operator to sync to K8s | — |
| 11 | Network policy | Enable VPC CNI network policies: tasky ingress only from the ALB, egress only to DNS + MongoDB | `vpc-cni` `enableNetworkPolicy`, `NetworkPolicy` |
| 12 | Guardrails at scale | AWS Organizations SCPs (deny public S3 policies, deny IAM `*:*`, region lock), Config conformance packs with auto-remediation, Kyverno/Gatekeeper admission policies (deny cluster-admin bindings to app SAs) | org-level |
