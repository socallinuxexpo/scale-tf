# IAM roles that GitHub Actions uses to run Terraform for this repo.
#
# This is a separate root module with its own state, applied by hand by an
# admin. CI has no permission to change these roles, so a pull request can
# never widen what CI is allowed to do.
#
#   cd bootstrap && terraform init && terraform apply
#
# When the main config starts managing a new kind of resource, the apply (and
# usually plan) role here needs the matching permissions first.

terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  backend "s3" {
    bucket       = "scaleconf-terraform-state"
    key          = "scale-tf/bootstrap.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = "us-east-1"

  allowed_account_ids = ["355993445259"]
}

locals {
  repo = "socallinuxexpo/scale-tf"
  # The repo uses GitHub's immutable OIDC subject ("owner@ID/repo@ID"), so a
  # deleted-and-recreated repo or org of the same name can't assume these
  # roles. IDs from: gh api repos/socallinuxexpo/scale-tf
  github_subject_prefix = "repo:socallinuxexpo@1061111/scale-tf@1495554132"

  # DNSSEC alarms are named "<domain> DNSSEC ...".
  alarm_prefixes = ["socallinuxexpo.", "southerncalifornialinuxexpo."]

  state_bucket = "scaleconf-terraform-state"
  state_key    = "scale-tf/terraform.tfstate"

  # The only hosted zones CI may change. Other events' zones in this
  # account are deliberately excluded.
  scale_zones = [
    "socallinuxexpo.org",
    "socallinuxexpo.com",
    "socallinuxexpo.net",
    "southerncalifornialinuxexpo.org",
    "southerncalifornialinuxexpo.com",
    "southerncalifornialinuxexpo.net",
  ]
}

data "aws_caller_identity" "current" {}

# Shared with other repos in the account, so referenced, not managed.
data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

data "aws_route53_zone" "scale" {
  for_each = toset(local.scale_zones)

  name = each.key
}

data "aws_kms_alias" "dnssec_ksk" {
  name = "alias/socallinuxexpo-org-dnssec-ksk"
}

locals {
  account_id = data.aws_caller_identity.current.account_id
  zone_arns  = [for z in data.aws_route53_zone.scale : z.arn]
  oidc       = "token.actions.githubusercontent.com"

  subjects = {
    pull_request = "${local.github_subject_prefix}:pull_request"
    production   = "${local.github_subject_prefix}:environment:production"
  }
}

data "aws_iam_policy_document" "trust" {
  for_each = local.subjects

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [data.aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc}:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc}:sub"
      values   = [each.value]
    }
  }
}

# --- Read access, shared by both roles --------------------------------------

data "aws_iam_policy_document" "read" {
  statement {
    sid = "ReadManagedServices"
    actions = [
      "route53:Get*",
      "route53:List*",
      "kms:Describe*",
      "kms:Get*",
      "kms:List*",
      "sns:Get*",
      "sns:List*",
      "cloudwatch:Describe*",
      "cloudwatch:List*",
    ]
    resources = ["*"]
  }

  statement {
    sid       = "StateList"
    actions   = ["s3:ListBucket"]
    resources = ["arn:aws:s3:::${local.state_bucket}"]
  }

  statement {
    sid       = "StateRead"
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${local.state_bucket}/${local.state_key}"]
  }
}

# --- Write access, apply role only -------------------------------------------

data "aws_iam_policy_document" "write" {
  statement {
    sid       = "StateWrite"
    actions   = ["s3:PutObject"]
    resources = ["arn:aws:s3:::${local.state_bucket}/${local.state_key}"]
  }

  # Only applies take the state lock. PR plans run with -lock=false, so a
  # plan can never hold the lock and make an apply on main fail.
  statement {
    sid       = "StateLock"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["arn:aws:s3:::${local.state_bucket}/${local.state_key}.tflock"]
  }

  statement {
    sid       = "ScaleZones"
    actions   = ["route53:*"]
    resources = local.zone_arns
  }

  statement {
    sid       = "Route53Changes"
    actions   = ["route53:GetChange"]
    resources = ["arn:aws:route53:::change/*"]
  }

  # Everything on the DNSSEC signing key except deleting or disabling it.
  statement {
    sid = "DnssecKey"
    actions = [
      "kms:CreateGrant",
      "kms:GetPublicKey",
      "kms:Sign",
      "kms:PutKeyPolicy",
      "kms:TagResource",
      "kms:UntagResource",
      "kms:UpdateKeyDescription",
      "kms:CreateAlias",
      "kms:UpdateAlias",
    ]
    resources = [data.aws_kms_alias.dnssec_ksk.target_key_arn]
  }

  statement {
    sid       = "DnssecKeyAlias"
    actions   = ["kms:CreateAlias", "kms:UpdateAlias"]
    resources = [data.aws_kms_alias.dnssec_ksk.arn]
  }

  statement {
    sid     = "DnssecAlerts"
    actions = ["sns:*"]
    resources = [
      "arn:aws:sns:us-east-1:${local.account_id}:route53-dnssec-alerts",
    ]
  }

  statement {
    sid = "DnssecAlarms"
    actions = [
      "cloudwatch:PutMetricAlarm",
      "cloudwatch:DeleteAlarms",
      "cloudwatch:EnableAlarmActions",
      "cloudwatch:DisableAlarmActions",
      "cloudwatch:TagResource",
      "cloudwatch:UntagResource",
    ]
    resources = [for d in local.alarm_prefixes : "arn:aws:cloudwatch:us-east-1:${local.account_id}:alarm:${d}*"]
  }
}

# --- Roles -------------------------------------------------------------------

resource "aws_iam_role" "plan" {
  name                 = "scale-tf-plan"
  description          = "GitHub Actions: terraform plan on PRs to ${local.repo}"
  assume_role_policy   = data.aws_iam_policy_document.trust["pull_request"].json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "plan_read" {
  role   = aws_iam_role.plan.id
  name   = "read"
  policy = data.aws_iam_policy_document.read.json
}

resource "aws_iam_role" "apply" {
  name                 = "scale-tf-apply"
  description          = "GitHub Actions: terraform apply on main of ${local.repo}"
  assume_role_policy   = data.aws_iam_policy_document.trust["production"].json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "apply_read" {
  role   = aws_iam_role.apply.id
  name   = "read"
  policy = data.aws_iam_policy_document.read.json
}

resource "aws_iam_role_policy" "apply_write" {
  role   = aws_iam_role.apply.id
  name   = "write"
  policy = data.aws_iam_policy_document.write.json
}

output "plan_role_arn" {
  value = aws_iam_role.plan.arn
}

output "apply_role_arn" {
  value = aws_iam_role.apply.arn
}

# --- Console guardrail ---------------------------------------------------------
#
# Humans with admin access may not change what this repo manages: those changes
# go through a PR and CI. An explicit Deny overrides AdministratorAccess. The CI
# apply role is not affected, because it's neither in the admin group nor ilan.
# Viewing (Get/List/Describe) stays allowed.
#
# This is a guardrail, not a lock: admins can still detach it. That's the
# break-glass procedure; see "Emergency DNS changes" in the README.

locals {
  dnssec_alerts_topic_arn = "arn:aws:sns:us-east-1:${local.account_id}:route53-dnssec-alerts"

  # Admin users and groups the guardrail applies to. ilan has
  # AdministratorAccess attached directly as well as through the group.
  guarded_groups = ["admin"]
  guarded_users  = ["ilan"]
}

data "aws_iam_policy_document" "deny_console_changes" {
  statement {
    sid    = "ScaleZonesViaTerraformOnly"
    effect = "Deny"
    actions = [
      "route53:ChangeResourceRecordSets",
      "route53:DeleteHostedZone",
      "route53:UpdateHostedZoneComment",
      "route53:ChangeTagsForResource",
      "route53:CreateKeySigningKey",
      "route53:DeleteKeySigningKey",
      "route53:ActivateKeySigningKey",
      "route53:DeactivateKeySigningKey",
      "route53:EnableHostedZoneDNSSEC",
      "route53:DisableHostedZoneDNSSEC",
      "route53:AssociateVPCWithHostedZone",
      "route53:DisassociateVPCFromHostedZone",
      "route53:CreateVPCAssociationAuthorization",
      "route53:DeleteVPCAssociationAuthorization",
    ]
    resources = local.zone_arns
  }

  statement {
    sid    = "DnssecKeyViaTerraformOnly"
    effect = "Deny"
    actions = [
      "kms:ScheduleKeyDeletion",
      "kms:CancelKeyDeletion",
      "kms:DisableKey",
      "kms:EnableKey",
      "kms:PutKeyPolicy",
      "kms:UpdateKeyDescription",
      "kms:EnableKeyRotation",
      "kms:DisableKeyRotation",
      "kms:TagResource",
      "kms:UntagResource",
      "kms:CreateAlias",
      "kms:UpdateAlias",
      "kms:DeleteAlias",
    ]
    resources = [
      data.aws_kms_alias.dnssec_ksk.target_key_arn,
      data.aws_kms_alias.dnssec_ksk.arn,
    ]
  }

  statement {
    sid    = "DnssecAlertsViaTerraformOnly"
    effect = "Deny"
    actions = [
      "sns:DeleteTopic",
      "sns:SetTopicAttributes",
      "sns:AddPermission",
      "sns:RemovePermission",
      "sns:Subscribe",
      "sns:Unsubscribe",
      "sns:SetSubscriptionAttributes",
      "sns:TagResource",
      "sns:UntagResource",
    ]
    resources = [
      local.dnssec_alerts_topic_arn,
      "${local.dnssec_alerts_topic_arn}:*", # its subscriptions
    ]
  }

  statement {
    sid    = "DnssecAlarmsViaTerraformOnly"
    effect = "Deny"
    actions = [
      "cloudwatch:PutMetricAlarm",
      "cloudwatch:DeleteAlarms",
      "cloudwatch:EnableAlarmActions",
      "cloudwatch:DisableAlarmActions",
      "cloudwatch:TagResource",
      "cloudwatch:UntagResource",
    ]
    resources = [for d in local.alarm_prefixes : "arn:aws:cloudwatch:us-east-1:${local.account_id}:alarm:${d}*"]
  }
}

resource "aws_iam_policy" "deny_console_changes" {
  name        = "scale-dns-terraform-only"
  description = "Blocks console/CLI changes to resources managed by ${local.repo}. Detach for emergencies; see its README."
  policy      = data.aws_iam_policy_document.deny_console_changes.json
}

resource "aws_iam_group_policy_attachment" "deny_console_changes" {
  for_each = toset(local.guarded_groups)

  group      = each.key
  policy_arn = aws_iam_policy.deny_console_changes.arn
}

resource "aws_iam_user_policy_attachment" "deny_console_changes" {
  for_each = toset(local.guarded_users)

  user       = each.key
  policy_arn = aws_iam_policy.deny_console_changes.arn
}
