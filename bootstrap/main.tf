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
  repo         = "socallinuxexpo/scale-tf"
  github_owner = "socallinuxexpo"
  # GitHub's numeric org ID; newer OIDC subject claims include it.
  github_owner_id = "1061111"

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

  # GitHub subject claims come in two shapes: plain "owner/repo", and the
  # newer one with immutable IDs, "owner@ID/repo@ID". Accept both. Once the
  # repo exists you can replace the trailing "*" with its numeric ID.
  subjects = {
    pull_request = [
      "repo:${local.repo}:pull_request",
      "repo:${local.github_owner}@${local.github_owner_id}/scale-tf@*:pull_request",
    ]
    production = [
      "repo:${local.repo}:environment:production",
      "repo:${local.github_owner}@${local.github_owner_id}/scale-tf@*:environment:production",
    ]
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
      test     = "StringLike"
      variable = "${local.oidc}:sub"
      values   = each.value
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

  # Plans take the state lock too, so concurrent runs don't race.
  statement {
    sid       = "StateLock"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["arn:aws:s3:::${local.state_bucket}/${local.state_key}.tflock"]
  }
}

# --- Write access, apply role only -------------------------------------------

data "aws_iam_policy_document" "write" {
  statement {
    sid       = "StateWrite"
    actions   = ["s3:PutObject"]
    resources = ["arn:aws:s3:::${local.state_bucket}/${local.state_key}"]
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
    resources = ["arn:aws:cloudwatch:us-east-1:${local.account_id}:alarm:socallinuxexpo*"]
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
