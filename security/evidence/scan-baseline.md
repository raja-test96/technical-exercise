# Scan evidence — application image and dependencies (local, 2026-11-28)

Tools: Trivy 0.63.0 (vuln DB of the day), govulncheck (latest, Go 1.27), Checkov 3.4.11, Trivy 0.76.2 (config).

## Container image — before vs after

| | Original upstream image | Rebuilt image |
|---|---|---|
| Base | `golang:1.19` → `alpine:3.17.0` (**EOSL**) | `golang:1.27-alpine` → `alpine:3.24.4` |
| OS packages (HIGH/CRITICAL) | 26 HIGH (libcrypto3/libssl3 3.0.7, …) | **0** |
| Go binary (HIGH/CRITICAL) | 64 HIGH, **2 CRITICAL** (stdlib 1.19.13: CVE-2024-24790, CVE-2025-68121; jwt-go CVE-2020-26160; x/crypto CVE-2021-43565, CVE-2022-27191, …) | **0** |
| Runs as | root | UID 10001 |
| Size | 42.5 MB | 56.1 MB |

Command: `trivy image --input <image.tar> --scanners vuln --severity HIGH,CRITICAL`

## Go dependencies — govulncheck (reachable from our code)

| | Original | After upgrades |
|---|---|---|
| Vulnerabilities your code is affected by | **14** (x/net ×11, x/text ×2, klauspost/compress ×1) | **0** (after also bumping transitive quic-go for GO-2026-5676) |

## Functional test (local, MongoDB 4.4 with auth, rebuilt image)

signup ✅ · login ✅ · wrong password rejected ✅ · todo page ✅ · create ×2 ✅ · list ✅ · update ✅ · delete ✅ ·
no-cookie request → 401 ✅ · data persists across app restart ✅ · data visible directly in MongoDB ✅ ·
password masked in logs (`mongodb://tasky:xxxxx@…`, 0 occurrences of the real password) ✅ ·
unauthenticated MongoDB query rejected ("command count requires authentication") ✅ ·
`/app/wizexercise.txt` present in the running container ✅ · process runs as `uid=10001(tasky)` ✅ ·
container refuses to start without `SECRET_KEY` ✅

## MongoDB VM bootstrap test (Ubuntu 20.04 container, real scripts, stubbed `aws`/`systemctl`)

MongoDB `v4.4.29` installed and held ✅ · users admin/tasky/backup created ✅ · unauthenticated read fails ✅ ·
app user can write `go-mongodb` ✅ · app user cannot read `admin` ✅ · two backups "uploaded" ✅ ·
backup restores and contains the test document ✅ · no passwords left on disk ✅

## IaC scanning

| Scanner | Result |
|---|---|
| Checkov 3.4.11 (blocking) | Terraform 396 passed / 0 failed / 35 skipped (each skip documented inline or in `.checkov.yaml`); Kubernetes 97 / 0 / 6 |
| Checkov — what it caught *before* suppression | W5 public bucket (CKV_AWS_54/56, CKV2_AWS_6), W4 IAM (CKV_AWS_107/109/110/111/356), public IP (CKV_AWS_88), public EKS endpoint (CKV_AWS_38/39), SA token mount (CKV_K8S_38) |
| Checkov — what it **missed** | W3 SSH 0.0.0.0/0 (rule uses `for_each` over a variable); the cluster-admin ClusterRoleBinding |
| Trivy config 0.76.2 (report) | caught **W3 SSH (AWS-0107)**, public bucket (AWS-0087/0093), EKS public endpoint (AWS-0040/0041) |
