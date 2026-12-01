# Bonus: HTTPS on a subdomain (`lab.todo.college`)

**Status:** live on `https://lab.todo.college`, verified 2026-12-01 (results in the README,
raw output in `security/evidence/tls-validation-2026-12-01.txt`). The exercise does not ask for TLS: the brief
wants a public ALB and the misconfigurations. HTTP-only is listed as finding **E2**. This shows how E2 is
remediated, without hiding any of the required weaknesses (W1–W6).

**Real-world timing (own account):** bootstrap + GoDaddy NS records, then delegation visible at 1.1.1.1 within
minutes. The TLS infra run took about 5 min (certificate validation ~1 min), and the app switch to HTTPS took about 8 min.
One bug was found on the first real run: preflight's zone lookup filter returned nothing, so TLS stayed off. It
was fixed in PR #8. The HTTP fallback worked as designed while TLS was off.

## What changes

| Layer | Change | Lifetime |
|---|---|---|
| Bootstrap (`bootstrap/main.tf`) | `aws_route53_zone.app`: public hosted zone for `app_domain` | **kept** across `teardown.sh`, so GoDaddy is updated once per account |
| Bootstrap | app-deploy role: `acm:ListCertificates`, `elasticloadbalancing:DescribeLoadBalancers`, `route53:ListHostedZonesByName`, `route53:GetChange`, and `ChangeResourceRecordSets` **only on that zone** | kept |
| Dev (`environments/dev/tls.tf`) | `aws_acm_certificate` + DNS validation records + `aws_acm_certificate_validation` | created and destroyed with the environment |
| `scripts/preflight.sh` | checks public DNS: if the domain is delegated to this account's zone, sets `enable_tls=true`, otherwise stays HTTP and prints the 4 name servers to set | every plan/apply |
| `kubernetes/ingress-tls.yaml` | listeners 80 + 443, ACM certificate, HTTP → 301 → HTTPS, TLS 1.2/1.3 policy | used only when a certificate is issued |
| `scripts/deploy-app.sh` | picks `ingress-tls.yaml` if an ISSUED certificate exists, then UPSERTs a Route 53 alias `A` record → ALB | every app deploy |
| `scripts/verify-deployment.sh` | tests `https://<domain>` (pinned to the ALB IP, so DNS caches don't matter), the redirect, and the end-to-end round trip | every app deploy |
| `scripts/teardown.sh` | deletes the alias record before the ALB, so it never dangles | teardown |
| `bootstrap.sh` / `configure-github.sh` | `APP_DOMAIN=... scripts/bootstrap.sh` creates the zone, prints the GoDaddy steps, sets GitHub variable `APP_DOMAIN` | once per account |

No new GitHub secrets. The only new GitHub variable is `APP_DOMAIN`, set by the script.

**Fail-safe by design.** With no `APP_DOMAIN`, or before GoDaddy delegates the domain, the
environment deploys exactly as on `main` (HTTP). TLS turns on by itself on the next run once DNS
matches. Nothing has to be toggled by hand.

## Apex or subdomain?

| | `todo.college` (apex) | `lab.todo.college` / `cloudlabs.todo.college` (subdomain per account) |
|---|---|---|
| GoDaddy step | change the domain's **nameservers** to the 4 Route 53 servers | add **4 NS records** for the subdomain (apex stays at GoDaddy) |
| Propagation | usually < 1–2 h, GoDaddy quotes up to 48 h | usually minutes (NS record TTL, 1 h at most) |
| Two accounts at once | no: the domain points at one account; moving it means changing nameservers again | yes: each account has its own subdomain, both work in parallel |
| URL in the demo | `https://todo.college` | `https://lab.todo.college` |

**Recommendation:** use a subdomain per account (`lab.` for your own account, `cloudlabs.` for
CloudLabs). It's faster to propagate, you never re-delegate, and both environments can run side by side.

## Does it work in another account (CloudLabs)?

Yes. Same code, same pipelines, with one manual step per account, because a new Route 53 zone
gets new name servers that only you can enter at GoDaddy:

```bash
aws configure                                         # CloudLabs keys
APP_DOMAIN=cloudlabs.todo.college scripts/bootstrap.sh  # zone + roles + GitHub vars, prints 4 name servers
# GoDaddy -> todo.college -> DNS -> add 4 NS records named "cloudlabs"
dig +short NS cloudlabs.todo.college @1.1.1.1         # wait until it shows the 4 servers
gh workflow run infra.yml -R raja-test96/technical-exercise -f action=apply   # approve; app deploy follows
```

If you forget the GoDaddy step, the deploy still succeeds over HTTP and the preflight log tells you what to set.

## Time and cost

| | Own account (currently torn down) | CloudLabs, on top of the normal deploy |
|---|---|---|
| Bootstrap re-run with `APP_DOMAIN` | ~3 min | ~3 min (part of bootstrap anyway) |
| GoDaddy records | ~5 min hands-on | ~5 min hands-on |
| DNS propagation (waiting) | minutes (subdomain) to hours (apex) | same |
| Infra apply (incl. ACM validation, ~2–10 min) | ~25–35 min | +2–10 min |
| App deploy (chained) | ~6–8 min | +1 min (alias record) |
| **Total** | **~45–60 min** if DNS is quick, +30–60 min slack for a first real run of untested code | **~10–20 min extra** + DNS wait |

Cost: Route 53 hosted zone **$0.50/month per account** (it survives teardown), DNS queries
negligible, the ACM public certificate is free, and the 443 listener costs nothing extra on the ALB.

## Not covered (say so if asked)
- The app's cookies still lack `Secure`/`HttpOnly` (finding A2). TLS protects the transport, not the cookie flags.
- No HSTS header, no WAF, no DNSSEC (DNSSEC needs a DS record at GoDaddy).
- If you move a domain's delegation away from an account while its environment runs, the next
  apply there turns TLS off and tries to delete a certificate that is still in use. Tear that environment down first.

## How to present it

Optional: it doesn't change the score on any stated requirement. Present it as "how I fixed E2" after the
required walkthrough:
- show `http://lab.todo.college` redirecting to HTTPS
- show the certificate in the browser
- show the Ingress diff: `kubernetes/ingress.yaml` vs `ingress-tls.yaml`

E2 stays visible in the code path: with no `APP_DOMAIN` (e.g. a fresh account before delegation), the same
pipeline deploys HTTP-only, exactly as the brief describes.
