# Deployment guide

## Prerequisites

| Tool | Version used | Notes |
|---|---|---|
| Terraform | 1.15.x (≥ 1.10 for S3 native locking) | |
| AWS CLI | v2 | credentials for an **admin** principal in the target account (bootstrap only) |
| kubectl / helm | 1.36 / 4.x | |
| Docker | 29.x | local image build/test |
| gh | 2.x | logged in with admin rights on the repo |

Region: `us-east-1`. The account must allow public S3 bucket policies. If account-level S3 Block
Public Access is on, the backup bucket policy is rejected: `aws s3control get-public-access-block --account-id <id>`.

## 1. Bootstrap (once per account)

```bash
aws sts get-caller-identity   # confirm these are the TARGET account's keys
scripts/bootstrap.sh          # state bucket, GitHub OIDC provider, 3 pipeline roles, then GitHub variables
scripts/configure-github.sh   # (first time only) environments, branch protection, repo security settings
```

`bootstrap.sh` keeps the bootstrap state local (git-ignored) and **per account** (Terraform workspace
`acct-<account-id>`; the first account stays in `default`). It reuses an existing GitHub OIDC provider and
finishes with `configure-github.sh --variables`, which overwrites the repository variables
(`TF_STATE_BUCKET`, the three role ARNs, `CLUSTER_ADMIN_PRINCIPALS_JSON` = the caller, `MONGO_SSH_PUBLIC_KEY`)
with this account's values.

**Optional: HTTPS on a subdomain [BONUS].** Run the bootstrap with a domain instead:

```bash
APP_DOMAIN=lab.todo.college scripts/bootstrap.sh   # also creates the Route 53 zone, sets the APP_DOMAIN variable,
                                                   # and prints the 4 name servers
# GoDaddy → todo.college → DNS → add 4 records: Type NS, Name "lab", one per name server
dig +short NS lab.todo.college @1.1.1.1            # wait until the 4 awsdns servers appear
```

The pipeline's preflight turns TLS on by itself once the delegation is visible: it adds the ACM certificate, then
the app deploy switches the Ingress to HTTPS and writes the alias record. Before that, everything deploys over
HTTP. Use a different subdomain per AWS account (e.g. `cloudlabs.todo.college`). Details: [tls.md](tls.md).

## 2. Infrastructure

**Via pipeline:** push to `main`. Then `infra` → `terraform plan` → approve the `infra-production`
deployment in the Actions UI → `apply` → `install-platform.sh` → the `app` workflow starts automatically
(build, scan, push, deploy, verify). A full rebuild is therefore one run plus one approval:
`gh workflow run infra.yml -R raja-test96/technical-exercise -f action=apply`.

**Locally:**
```bash
ssh-keygen -t ed25519 -f ~/.ssh/wiz-exercise-mongo -N ''
cd infrastructure/terraform/environments/dev
cat > local.auto.tfvars <<EOF    # git-ignored
ssh_public_key = "$(cat ~/.ssh/wiz-exercise-mongo.pub)"
cluster_admin_principal_arns = { me = "$(aws sts get-caller-identity --query Arn --output text)" }
EOF
terraform init -backend-config="bucket=$(terraform -chdir=../../bootstrap output -raw state_bucket)"
terraform plan -out tfplan && terraform apply tfplan     # ~20 min (EKS)
cd - && scripts/install-platform.sh
```

Then check that the MongoDB VM bootstrapped (about 3–5 minutes after the instance starts):
```bash
ssh -i ~/.ssh/wiz-exercise-mongo ubuntu@$(terraform -chdir=infrastructure/terraform/environments/dev output -raw mongodb_public_ip) \
  'sudo tail -3 /var/log/mongo-bootstrap.log; systemctl list-timers mongo-backup.timer'
```

## 3. Application

**Via pipeline:** any push to `main` touching `application/` or `kubernetes/` runs test → build → scan → push → deploy → verify.

**Locally:**
```bash
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
REG=$ACCOUNT.dkr.ecr.us-east-1.amazonaws.com; TAG=$(git rev-parse --short HEAD)
aws ecr get-login-password | docker login -u AWS --password-stdin $REG
docker build --target release --build-arg GIT_SHA=$TAG --build-arg BUILD_DATE=$(date -u +%FT%TZ) \
  -t $REG/tasky:$TAG application/tasky
docker push $REG/tasky:$TAG
scripts/deploy-app.sh $REG/tasky:$TAG
scripts/verify-deployment.sh
```

## 4. Teardown

```bash
scripts/teardown.sh        # deletes the Ingress (ALB) first, then terraform destroy
# or: Actions → infra → Run workflow → action=destroy (approval required)
```
The bootstrap stack is kept. Remove it with `terraform -chdir=infrastructure/terraform/bootstrap destroy`
after emptying the state bucket (it has `prevent_destroy`).

Note: `aws_ebs_encryption_by_default` is an account/region setting. Destroying the stack turns it off again.

## Moving to the Wiz CloudLabs account (or any other account)

Nothing in the code is account-specific: names derive from the account ID, and the pipelines read
everything account-specific from repository variables that `bootstrap.sh` rewrites.

1. Tear down the current environment first (`scripts/teardown.sh`) if you no longer need it. Both
   accounts share one set of repository variables, so the pipelines can target only one account at a time.
2. `aws configure` with the CloudLabs keys, then `aws sts get-caller-identity`.
3. `scripts/bootstrap.sh` (answer `y` after checking the masked account ID).
4. Actions → `infra` → Run workflow → `apply` → approve `infra-production`. The `app` workflow then
   starts by itself and deploys the application.

What the pipeline handles on its own (`scripts/preflight.sh`, runs before every plan/apply):

| Situation in the new account | What happens |
|---|---|
| AWS Config recorder already exists | reused; only our 10 rules are added (`manage_config_recorder=false`) |
| GuardDuty / Security Hub already enabled | not managed by Terraform (`enable_guardduty` / `enable_securityhub=false`), still active |
| `CLUSTER_ADMIN_PRINCIPALS_JSON` still holds the old account's ARN | that principal is skipped with a Terraform warning; re-run `configure-github.sh --variables` |
| Account-level S3 Block Public Access on | preflight **fails fast** with the fix: the public backup bucket [W5] is required, and changing an account-wide control is your decision |

Still worth checking by hand: service control policies that block a service (Config, GuardDuty,
Inspector, EKS) and quotas (VPCs, Elastic IPs, vCPUs), which no read-only check can fully predict.
