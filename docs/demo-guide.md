# Live demo guide

Run from a shell with AWS credentials for the lab account. Variables used throughout:

```bash
cd technical-exercise
TF="terraform -chdir=infrastructure/terraform/environments/dev"
REGION=$($TF output -raw region); CLUSTER=$($TF output -raw cluster_name)
VM_IP=$($TF output -raw mongodb_public_ip); BUCKET=$($TF output -raw backup_bucket)
aws eks update-kubeconfig --region $REGION --name $CLUSTER
ALB=$(kubectl -n tasky get ingress tasky -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')
APP=$(cat .app-url 2>/dev/null || echo https://lab.todo.college)   # [BONUS] TLS; falls back to http://$ALB without a domain
```

**Pre-flight (T-15 min):**
- `aws sts get-caller-identity` shows the IAM user, **not root**
- `kubectl get nodes`
- open `$APP`
- SSH to the VM once (host key)
- `systemctl list-timers mongo-backup.timer` shows a `LAST` run (environment up for more than 24 hours)
- alarm `wiz-exercise-UnauthorizedAPICalls` is `OK`, so a red alarm during the demo means *your* action
- Actions and Security tabs open in the browser
- AWS console tabs: Config rules, Security Hub, GuardDuty, Inspector, CloudTrail

## 1. Infrastructure (≈3 min)
```bash
aws ec2 describe-subnets --filters Name=vpc-id,Values=$($TF output -raw vpc_id) \
  --query 'Subnets[].{cidr:CidrBlock,az:AvailabilityZone,public:MapPublicIpOnLaunch,name:Tags[?Key==`Name`]|[0].Value}' --output table
kubectl get nodes -o wide                       # INTERNAL-IPs in 10.0.10.0/23 / 10.0.12.0/23, no EXTERNAL-IP → private
aws eks describe-cluster --name $CLUSTER --query 'cluster.{version:version,subnets:resourcesVpcConfig.subnetIds,logging:logging.clusterLogging[0].types}'
```

## 2. Kubernetes (≈5 min)
```bash
kubectl get ns --show-labels | grep tasky       # PSA labels
kubectl -n tasky get deploy,rs,pods,svc,ingress -o wide
kubectl -n tasky get configmap tasky-config -o yaml
kubectl -n tasky get sa tasky -o yaml
kubectl get clusterrolebinding tasky-cluster-admin -o wide
kubectl auth can-i '*' '*' --as=system:serviceaccount:tasky:tasky          # yes  [W6]
kubectl -n tasky get deploy tasky -o jsonpath='{range .spec.template.spec.containers[0].env[*]}{.name}{" <- "}{.valueFrom.secretKeyRef.name}{"/"}{.valueFrom.secretKeyRef.key}{"\n"}{end}'
kubectl -n tasky exec deploy/tasky -- printenv MONGODB_URI | sed -E 's#://([^:]+):[^@]+@#://\1:****@#'
kubectl -n tasky logs deploy/tasky --tail=20    # note: password redacted in "Connected to MONGO"
kubectl -n kube-system get deploy aws-load-balancer-controller
```

## 3. wizexercise.txt (≈2 min)
```bash
# how it got in: application/tasky/Dockerfile (RUN printf ... > /app/wizexercise.txt)
IMAGE=$(kubectl -n tasky get deploy tasky -o jsonpath='{.spec.template.spec.containers[0].image}')
docker run --rm --entrypoint cat $IMAGE /app/wizexercise.txt        # in the image (needs ECR login)
kubectl -n tasky exec deploy/tasky -- ls -l /app/                    # in the running container
kubectl -n tasky exec deploy/tasky -- cat /app/wizexercise.txt
```

## 4. App + data in MongoDB (≈5 min)
1. Browser `$APP` (`https://lab.todo.college`): sign up, log in, add 2 todos, complete one, delete one.
2. Prove it is in the database:
```bash
ssh -i ~/.ssh/wiz-exercise-mongo ubuntu@$VM_IP
  mongod --version | head -1                                   # v4.4.29  [W2]
  lsb_release -d                                               # Ubuntu 20.04  [W1]
  mongo --quiet --eval 'db.getSiblingDB("go-mongodb").todos.find()'   # fails: requires authentication
  P=$(aws secretsmanager get-secret-value --secret-id wiz-exercise/mongodb --query SecretString --output text \
      | python3 -c 'import json,sys;print(json.load(sys.stdin)["admin_password"])')
  mongo --quiet -u admin -p "$P" --authenticationDatabase admin go-mongodb \
      --eval 'db.user.find({},{password:0}).forEach(printjson); db.todos.find().forEach(printjson)'
  systemctl list-timers mongo-backup.timer; journalctl -u mongo-backup -n 5 --no-pager
```
3. Network restriction: from a non-EKS host, `nc -zv -w3 $VM_IP 27017` times out. From a pod:
   `kubectl -n tasky run nc --rm -it --image=busybox:1.37 --restart=Never -- nc -zv -w3 <private-ip> 27017` → open.

## 5. Backups + security controls (≈10 min)
```bash
# Public listing and download - no credentials  [W5]
curl -s "https://$BUCKET.s3.amazonaws.com/?list-type=2&prefix=backups/" | grep -o '<Key>[^<]*</Key>'
# Impact: anyone can read every user's e-mail and password hash out of the newest dump
K=$(curl -s "https://$BUCKET.s3.amazonaws.com/?list-type=2&prefix=backups/" | grep -o '<Key>[^<]*' | sed 's/<Key>//' | sort | tail -1)
curl -s "https://$BUCKET.s3.amazonaws.com/$K" | zcat | strings | grep -cE '\$2a\$'     # number of bcrypt hashes exposed
# Detective: Config rules
aws configservice describe-compliance-by-config-rule --query 'ComplianceByConfigRules[].[ConfigRuleName,Compliance.ComplianceType]' --output table
# Detective: Security Hub / Inspector / GuardDuty
aws securityhub get-findings --filters '{"RecordState":[{"Value":"ACTIVE","Comparison":"EQUALS"}],"ComplianceStatus":[{"Value":"FAILED","Comparison":"EQUALS"}]}' \
  --query 'Findings[].[Severity.Label,Title,Resources[0].Id]' --output table --max-items 25
aws inspector2 list-findings --filter-criteria '{"resourceType":[{"comparison":"EQUALS","value":"AWS_EC2_INSTANCE"}]}' \
  --query 'findings[].[severity,title]' --output table --max-items 15
aws guardduty list-findings --detector-id $(aws guardduty list-detectors --query 'DetectorIds[0]' --output text)
# Audit: who downloaded the backups (CloudTrail data events)
aws logs filter-log-events --log-group-name $($TF output -raw cloudtrail_log_group) \
  --filter-pattern '{ $.eventName = "GetObject" }' --max-items 5 --query 'events[].message' --output text | head -c 1500
```

**Preventative control live (permissions boundary):** run on the VM. See §6.

## 6. Simulated attack (optional, ≈5 min)
From the VM (as an attacker with the instance-role credentials):
```bash
AMI=$(aws ec2 describe-images --owners 099720109477 --filters 'Name=name,Values=ubuntu/images/hvm-ssd/ubuntu-focal-20.04-amd64-server-*' --query 'sort_by(Images,&CreationDate)[-1].ImageId' --output text --include-deprecated)
T=$(curl -s -X PUT http://169.254.169.254/latest/api/token -H 'X-aws-ec2-metadata-token-ttl-seconds: 300')
MAC=$(curl -s -H "X-aws-ec2-metadata-token: $T" http://169.254.169.254/latest/meta-data/mac)
SUBNET=$(curl -s -H "X-aws-ec2-metadata-token: $T" http://169.254.169.254/latest/meta-data/network/interfaces/macs/$MAC/subnet-id)
# 1) W4 works: allowed small instance (dry run)                        -> DryRunOperation (would succeed)
aws ec2 run-instances --dry-run --image-id $AMI --subnet-id $SUBNET --instance-type t3.micro --metadata-options HttpTokens=required
# 2) boundary blocks crypto-mining size                                -> explicit deny in a permissions boundary
aws ec2 run-instances --dry-run --image-id $AMI --subnet-id $SUBNET --instance-type c5.4xlarge --metadata-options HttpTokens=required
# 3) boundary blocks audit tampering                                   -> AccessDenied + alarm AuditTamperAttempts
aws cloudtrail stop-logging --name wiz-exercise-trail
# 4) boundary blocks IAM escalation                                    -> AccessDenied
aws iam create-user --user-name backdoor
```
Then show CloudTrail (`errorCode: AccessDenied`, `userIdentity.arn` = instance role) and the CloudWatch alarm.
- EC2 **dry-run** denials (steps 1–2) appear only in the terminal: AWS doesn't deliver them to CloudTrail. Steps 3–4 are in CloudTrail.
- `AuditTamperAttempts` is the clean alarm (only step 3 triggers it). `UnauthorizedAPICalls` fires on *any* denied call,
  including console browsing (Billing, Organizations, Resource Explorer), so avoid those pages just before the demo.

From a pod (W6):
```bash
kubectl -n tasky exec deploy/tasky -- sh -c 'TOKEN=$(cat /var/run/secrets/kubernetes.io/serviceaccount/token);
  wget -qO- --no-check-certificate --header "Authorization: Bearer $TOKEN" \
  https://kubernetes.default.svc/api/v1/namespaces/kube-system/secrets | head -c 400'
```
Then show the EKS audit log entry for `system:serviceaccount:tasky:tasky` in CloudWatch Logs Insights:
```
fields @timestamp, verb, objectRef.resource, objectRef.namespace
| filter user.username = "system:serviceaccount:tasky:tasky" | sort @timestamp desc | limit 20
```

## 7. Pipelines (≈5 min)
GitHub → Actions: `infra` run (Checkov gate, plan summary, **approval** for `infra-production`), `app` run
(Trivy gate, SBOM, deploy, verification output) → Security tab (Checkov/Trivy/CodeQL SARIF) → Settings
(branch protection, environments, secret scanning). Optional: open a PR that downgrades `golang-jwt` to show the gate failing.

## 8. Bonus: HTTPS on a subdomain (≈2 min)
Present it as "how I fixed finding E2". It isn't part of the required build.
```bash
dig +short NS lab.todo.college @1.1.1.1                          # delegated to Route 53
curl -sI http://lab.todo.college | head -3                       # 301 -> https://lab.todo.college:443/
curl -s -o /dev/null -w '%{http_code}\n' https://lab.todo.college/   # 200
echo | openssl s_client -connect lab.todo.college:443 -servername lab.todo.college 2>/dev/null \
  | openssl x509 -noout -subject -issuer -dates                  # CN=lab.todo.college, issuer Amazon
diff kubernetes/ingress.yaml kubernetes/ingress-tls.yaml          # the whole Kubernetes-side change
```
