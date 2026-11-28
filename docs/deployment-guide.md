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
cd infrastructure/terraform/bootstrap
terraform init
terraform apply            # state bucket, GitHub OIDC provider, 3 pipeline roles
# If the account already has the GitHub OIDC provider:  -var create_github_oidc_provider=false
cd -
scripts/configure-github.sh --variables   # environments, branch protection, Actions variables
```

The bootstrap state is local (`bootstrap/terraform.tfstate`, git-ignored). Keep it safe or import later.

## 2. Infrastructure

**Via pipeline:** push to `main`. Then `infra` → `terraform plan` → approve the `infra-production`
deployment in the Actions UI → `apply` → `install-platform.sh`.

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

## Moving to the Wiz CloudLabs account

1. Configure CLI credentials for the CloudLabs account and confirm with `aws sts get-caller-identity`.
2. Check guardrails: account S3 BPA, which services are allowed (Config, GuardDuty, Security Hub, Inspector), and service quotas.
   Disable any blocked service with the `enable_*` variables.
3. Run steps 1–3. Nothing in the code is account-specific. Names derive from the account ID.
