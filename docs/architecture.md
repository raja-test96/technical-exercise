# Architecture

## Request and data flow

1. A user opens `https://lab.todo.college/` (**[BONUS]**; without `APP_DOMAIN` it's `http://<alb-dns>/`).
   GoDaddy delegates the `lab` subdomain to a Route 53 zone, whose alias record points at the **ALB**
   (internet-facing, public subnets). Port 80 answers `301 → https`. Port 443 terminates TLS 1.2/1.3 with an
   ACM certificate for `lab.todo.college`. The ALB forwards plain HTTP to the **pod IPs** of the `tasky`
   Service (`target-type: ip`); there is no NodePort hop. Details: [tls.md](tls.md).
2. The pod (private subnet, EKS managed node) handles signup/login/todos and talks to MongoDB at
   `mongodb://tasky:<pw>@<vm-private-ip>:27017/go-mongodb?authSource=admin`, injected as the
   `MONGODB_URI` environment variable from the `tasky-secrets` Kubernetes Secret.
3. The MongoDB security group admits 27017 **only** from the EKS cluster security group, which is
   attached to the managed nodes; with the VPC CNI, pod traffic leaves through node ENIs and
   carries that SG.
4. Every day at 02:00 UTC a **systemd timer** on the VM runs `mongo-backup.sh`: it fetches the
   backup user's password from Secrets Manager, runs `mongodump --archive --gzip`, and uploads the
   archive to `s3://wiz-exercise-mongo-backups-<acct>/backups/`.

## Network

| Subnet | CIDR | Route | Contents |
|---|---|---|---|
| public-a / public-b | 10.0.0.0/24, 10.0.1.0/24 | 0.0.0.0/0 → IGW | ALB, NAT GW (a), MongoDB VM (a) |
| private-a / private-b | 10.0.10.0/23, 10.0.12.0/23 | 0.0.0.0/0 → NAT | EKS nodes + pods |

- Gateway VPC endpoint for S3 (free): ECR layer pulls and backup uploads skip the NAT gateway.
- The default security group is stripped of all rules.
- VPC flow logs (ALL) → CloudWatch Logs (KMS-encrypted). These show the internet SSH scanning against the VM.
- Single NAT gateway: a cost trade-off. Production would use one per AZ.

## Identity and secrets

| Principal | How it authenticates | What it can do |
|---|---|---|
| GitHub `infra` plan job | OIDC → `wiz-exercise-gha-infra-plan` (trust: PRs + main) | ReadOnlyAccess + state bucket + project secrets (refresh) |
| GitHub `infra` apply job | OIDC → `wiz-exercise-gha-infra-apply` (trust: **environment `infra-production`** only) | AdministratorAccess, but only after a required reviewer approves |
| GitHub `app` deploy job | OIDC → `wiz-exercise-gha-app-deploy` (trust: environment `app-production`) | push to the `tasky` ECR repo, describe the one cluster, read the one app secret |
| EKS nodes | instance profile | worker, CNI, ECR pull-only |
| AWS LB Controller | **EKS Pod Identity** | upstream LBC policy (v3.7.0) |
| MongoDB VM | instance profile + **permissions boundary** | ⚠ `ec2:*` + `iam:PassRole *` (intentional W4), own secret, `PutObject` to backups |
| Tasky pods | ServiceAccount `tasky` | ⚠ `cluster-admin` (intentional W6) |

- **Secrets**: Terraform generates the passwords and JWT key (`random_password`) and stores them in Secrets
  Manager under the platform KMS key. The VM reads its secret at boot, so passwords never appear in EC2
  user-data, which anyone with `ec2:DescribeInstanceAttribute` can read. The app pipeline copies the app
  secret into the `tasky-secrets` K8s Secret, which EKS envelope-encrypts with KMS.
- **Cluster access** uses EKS access entries (API auth mode). There is no `aws-auth` ConfigMap to drift.
  `bootstrap_cluster_creator_admin_permissions = false`, so admin access is explicit in code.
- **Nodes enforce IMDSv2 with hop limit 1**, so pods cannot read the node role's credentials. Because of
  that, the LB controller receives region and VPC ID explicitly.

## Why these choices

| Decision | Alternative considered | Reason |
|---|---|---|
| EKS managed node group | EKS Auto Mode / Fargate | Full visibility into nodes and add-ons for the demo. Fargate cannot run the DaemonSets GuardDuty runtime needs |
| AWS LB Controller + Ingress | Service `type: LoadBalancer` (NLB) | The exercise asks for an Ingress. ALB gives L7 routing and health checks |
| Pod Identity for LBC | IRSA | No OIDC provider or trust-policy JSON per role. It is the current AWS-recommended path |
| Own Terraform modules | terraform-aws-modules/eks | Every line can be explained in the interview, and no community-module upgrade churn |
| systemd timer for backups | cron | Logs land in the journal, `Persistent=true` catches up missed runs, and `systemctl list-timers` shows the next run |
| Mongo 4.4 on Ubuntu 20.04 | 3.6 on 18.04 | Both are EOL (meets "outdated"). 4.4 packages and the 20.04 AMI are still installable, so the build is reproducible |
| Secrets Manager → K8s Secret in the pipeline | External Secrets Operator / CSI driver | One fewer controller to run. ESO is listed as an improvement |
| Public EKS endpoint | Private-only + self-hosted runner | GitHub-hosted runners have no fixed IPs. This is an accepted risk (IAM-authenticated) |

## Cost (us-east-1, on-demand, approx.)

EKS control plane $73/mo, 2× t3.medium about $61, NAT GW about $33 plus data, ALB about $18, t3.small VM about $15,
public IPv4 about $15, logs/Config/KMS/Secrets about $10–20. GuardDuty, Inspector and Security Hub are free during their trials.
**About $8/day.** Tear down when idle (`scripts/teardown.sh`).
