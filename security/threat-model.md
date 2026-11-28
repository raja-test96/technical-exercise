# Threat model and attack paths

## Assets
1. User data in MongoDB (emails, bcrypt hashes, todos), both live and in backups.
2. The AWS account (compute spend, other workloads, audit trail).
3. The Kubernetes cluster (workloads, Secrets).

## Trust boundaries
Internet ↔ ALB · Internet ↔ VM:22 · Internet ↔ S3 (public) · pods ↔ K8s API · VM ↔ AWS APIs (instance role) · GitHub ↔ AWS (OIDC)

## Attack path 1 — Internet → database contents (no exploit needed)
```
Internet ──(anonymous ListBucket)──► S3 backups [W5] ──(GetObject)──► mongodump archive
        ──(mongorestore locally)──► all users + bcrypt hashes + todos ──► offline cracking / credential stuffing
```
*One step, zero skill.* This is the highest-likelihood path. It is caught by Config/Security Hub (posture) and
CloudTrail data events (activity).

## Attack path 2 — Web app → cluster takeover → database
```
Internet ─► ALB ─► Tasky pod (RCE / vulnerable dependency / SSRF)          [A1/A2 show the app is weak]
   └► read SA token (/var/run/secrets/...)  ─► K8s API as cluster-admin    [W6]
        ├► get secret tasky-secrets ─► MONGODB_URI (+ JWT key: forge any session)
        ├► pod → 27017 (allowed: pods carry the EKS cluster SG) ─► MongoDB 4.4 [W2]
        └► create workloads/RBAC in other namespaces (persistence)
```

## Attack path 3 — SSH → VM → AWS account
```
Internet ─► SSH :22 [W3] (leaked key / old OpenSSH on Ubuntu 20.04 [W1])
   └► root on DB host ─► data directly (local mongod, W2)
   └► IMDSv2 token ─► instance role creds (ec2:* + iam:PassRole *) [W4]
        ├► run-instances (mining)         ── BLOCKED for large types/other regions by the boundary
        ├► run-instances with the EKS node instance profile ─► join cluster as a node?  (PassRole *)
        ├► snapshot volumes + share them  ── allowed (ec2:*); detected via CloudTrail
        ├► open SGs / delete flow logs    ── SG changes alarmed; flow-log deletion BLOCKED by the boundary
        └► stop CloudTrail / Config       ── DENIED (role has no such permission; boundary Deny is the backstop
                                              if it is ever granted). Alarm AuditTamperAttempts fired (verified)
```

## Toxic combination (what a CNAPP like Wiz would correlate)
A **publicly exposed VM** with an **end-of-life OS and database**, **SSH open to the world**, an **admin-like
role**, which **holds sensitive data** that is **also published in a public bucket**. Each finding alone is
medium to high. Together they form a short, realistic path from the internet to data plus account-level
compute control. Native AWS tools report them as separate findings (Config rule, Inspector CVE, IAM
analysis). Correlating them into one attack path is the value an agentless graph-based tool adds. *(Not
demonstrated with Wiz here: no tenant was provided.)*

## STRIDE (abridged)

| Threat | Where | Control in place |
|---|---|---|
| Spoofing | forged JWT | `SECRET_KEY` required, 48-char random, from Secrets Manager |
| Tampering | images | immutable ECR tags, scanned bytes are the pushed bytes, OIDC-only pipeline |
| Repudiation | AWS/K8s actions | CloudTrail (multi-region, log validation), EKS audit logs |
| Information disclosure | backups, logs | ⚠ W5; URI redaction in app logs; KMS on Secrets/logs |
| DoS | ALB → pods | 2 replicas, readiness probes (no WAF; listed improvement) |
| Elevation of privilege | W4, W6 | permissions boundary (W4); PSA baseline in `tasky` (partial for W6) |
