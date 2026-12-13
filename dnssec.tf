# DNSSEC signing for all of SCALE's domains (the same list as the records in
# dns_socallinuxexpo.tf, so adding a domain there signs it too).
#
# All zones share one KMS key (ECC_NIST_P256, as Route 53 requires; it must
# live in us-east-1). Each zone has its own key-signing key (KSK).
#
# Signing has no effect until the domain's DS record is added at the
# registrar; until then resolvers treat the zone as unsigned. To get a zone's
# DS values:
#   aws route53 get-dnssec --hosted-zone-id <id> \
#     --query 'KeySigningKeys[].[KeyTag,SigningAlgorithmType,DigestAlgorithmType,DigestValue]'
#
# Rotating a KSK is a multi-step process involving the DS records at the
# registrar: see https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/dns-configuring-dnssec-ksk.html
# Do not remove or rename a KSK here without doing that first, or the zone
# will stop validating.

locals {
  # Keyed "socallinuxexpo_org" etc. (the keys predate this loop; changing
  # them would make Terraform replace the existing KSKs).
  dnssec_zones = {
    for d in local.socallinuxexpo_domains : replace(d, ".", "_") => {
      domain  = d
      zone_id = module.socallinuxexpo[d].zone_id
      # KSK names are part of the key's identity; don't change existing ones.
      ksk = "${replace(d, ".", "_")}_ksk_2026"
    }
  }
}

data "aws_caller_identity" "current" {}

resource "aws_kms_key" "dnssec_ksk" {
  customer_master_key_spec = "ECC_NIST_P256"
  key_usage                = "SIGN_VERIFY"
  deletion_window_in_days  = 30

  policy = jsonencode({
    Version = "2012-10-17"
    Id      = "dnssec-policy"
    Statement = [
      {
        Sid       = "Enable IAM User Permissions"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:root" }
        Action    = "kms:*"
        Resource  = "*"
      },
      {
        Sid       = "Allow Route 53 DNSSEC Service"
        Effect    = "Allow"
        Principal = { Service = "dnssec-route53.amazonaws.com" }
        Action    = ["kms:DescribeKey", "kms:GetPublicKey", "kms:Sign"]
        Resource  = "*"
        Condition = {
          StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.current.account_id }
          ArnLike      = { "aws:SourceArn" = "arn:aws:route53:::hostedzone/*" }
        }
      },
      {
        Sid       = "Allow Route 53 DNSSEC to CreateGrant"
        Effect    = "Allow"
        Principal = { Service = "dnssec-route53.amazonaws.com" }
        Action    = "kms:CreateGrant"
        Resource  = "*"
        Condition = {
          Bool = { "kms:GrantIsForAWSResource" = "true" }
        }
      },
    ]
  })

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_kms_alias" "dnssec_ksk" {
  name          = "alias/socallinuxexpo-org-dnssec-ksk"
  target_key_id = aws_kms_key.dnssec_ksk.key_id
}

resource "aws_route53_key_signing_key" "this" {
  for_each = local.dnssec_zones

  hosted_zone_id             = each.value.zone_id
  key_management_service_arn = aws_kms_key.dnssec_ksk.arn
  name                       = each.value.ksk
}

resource "aws_route53_hosted_zone_dnssec" "this" {
  for_each = local.dnssec_zones

  hosted_zone_id = aws_route53_key_signing_key.this[each.key].hosted_zone_id
}

# Alerting, for every signed zone.

resource "aws_sns_topic" "dnssec_alerts" {
  name = "route53-dnssec-alerts"
}

resource "aws_sns_topic_subscription" "dnssec_alerts_email" {
  topic_arn = aws_sns_topic.dnssec_alerts.arn
  protocol  = "email"
  endpoint  = "scale-infra@lists.linuxfests.org"
}

resource "aws_cloudwatch_metric_alarm" "dnssec_internal_failure" {
  for_each = local.dnssec_zones

  alarm_name          = "${each.value.domain} DNSSEC internal failure"
  namespace           = "AWS/Route53"
  metric_name         = "DNSSECInternalFailure"
  dimensions          = { HostedZoneId = each.value.zone_id }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  datapoints_to_alarm = 1
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.dnssec_alerts.arn]
}

resource "aws_cloudwatch_metric_alarm" "dnssec_ksk_needs_action" {
  for_each = local.dnssec_zones

  alarm_name          = "${each.value.domain} DNSSEC keys need action"
  namespace           = "AWS/Route53"
  metric_name         = "DNSSECKeySigningKeysNeedingAction"
  dimensions          = { HostedZoneId = each.value.zone_id }
  statistic           = "Maximum"
  period              = 300
  evaluation_periods  = 1
  datapoints_to_alarm = 1
  threshold           = 0
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "missing"
  alarm_actions       = [aws_sns_topic.dnssec_alerts.arn]
}

# The alarms used to exist only for socallinuxexpo.org, as single resources.
# These keep Terraform from deleting and recreating them. Safe to remove once
# this has been applied.
moved {
  from = aws_cloudwatch_metric_alarm.dnssec_internal_failure
  to   = aws_cloudwatch_metric_alarm.dnssec_internal_failure["socallinuxexpo_org"]
}

moved {
  from = aws_cloudwatch_metric_alarm.dnssec_ksk_needs_action
  to   = aws_cloudwatch_metric_alarm.dnssec_ksk_needs_action["socallinuxexpo_org"]
}
