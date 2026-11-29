# Optional HTTPS for the application (bonus: remediates finding E2 "HTTP-only ALB").
#
#   app_domain : the domain whose Route 53 zone the bootstrap stack created (GitHub variable APP_DOMAIN)
#   enable_tls : set to true by scripts/preflight.sh ONLY once public DNS shows that GoDaddy
#                delegates app_domain to that zone. Before that, ACM DNS validation could never
#                finish (the apply would hang, then fail), so the environment deploys HTTP-only
#                exactly as before and nothing errors.
#
# The ALB is created by the AWS Load Balancer Controller, not by Terraform: scripts/deploy-app.sh
# finds this certificate by domain name, switches the Ingress to HTTPS (HTTP -> 301 -> HTTPS)
# and points the domain at the ALB.

locals {
  tls_enabled = var.enable_tls && var.app_domain != ""
}

data "aws_route53_zone" "app" {
  count        = local.tls_enabled ? 1 : 0
  name         = var.app_domain
  private_zone = false
}

resource "aws_acm_certificate" "app" {
  count             = local.tls_enabled ? 1 : 0
  domain_name       = var.app_domain
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "cert_validation" {
  for_each = {
    for o in flatten(aws_acm_certificate.app[*].domain_validation_options) : o.domain_name => o
  }
  zone_id         = data.aws_route53_zone.app[0].zone_id
  name            = each.value.resource_record_name
  type            = each.value.resource_record_type
  records         = [each.value.resource_record_value]
  ttl             = 60
  allow_overwrite = true
}

resource "aws_acm_certificate_validation" "app" {
  count                   = local.tls_enabled ? 1 : 0
  certificate_arn         = aws_acm_certificate.app[0].arn
  validation_record_fqdns = [for r in aws_route53_record.cert_validation : r.fqdn]

  timeouts {
    create = "30m"
  }
}
