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

# The EC2 resources managed in ../ec2.tf and ../rds.tf. CI may only touch
# these; keep these lists in step with those files.
locals {
  scale_instance_ids = [
    "i-0c1307b7c23540cc1", # scale-web-centos10
    "i-06a3119512aa64b28", # scale-web-centos10-staging
    "i-04af2a977339ac9e4", # scale-reg-centos10
    "i-03bd05ea400e7bf35", # scale-lists-centos9
  ]
  scale_security_group_ids = [
    "sg-0ca44a0a49d8326fb", # scale-web
    "sg-0c61df5487f85dd0a", # scale-scalereg
    "sg-0bdf33e6b57b5daf0", # scale-lists
    "sg-0ad81110d226d3b64", # drupal-db
    "sg-0a2997377acf9310e", # scalereg-db
    "sg-04f399a55724a9fa3", # mailman3-db
  ]
  scale_eip_allocation_ids = [
    "eipalloc-088a1fa72adef14a2", # scale-web-centos10
    "eipalloc-0b28b9d663818cdaa", # scale-reg-centos10
    "eipalloc-037183eab67108a29", # scale-lists-centos9
  ]
}

# The S3 buckets managed in ../s3.tf. CI gets their bucket-level settings
# only, never their objects: several hold database backups.
locals {
  scale_s3_buckets = [
    "scale-ami-images",
    "scale-drupal-backups",
    "scale-drupal-static",
    "scale-legacy-web",
    "scale-listmonk-backups",
    "scale-mailman-backups",
    "scale-packages",
    "scale-video",
    "scale16x-files",
  ]
  scale_s3_bucket_arns = [for b in local.scale_s3_buckets : "arn:aws:s3:::${b}"]

  # Changing bucket settings (not objects). s3:PutBucket* doesn't include
  # PutObject. Deleting a lifecycle configuration or ownership controls is
  # authorized by the matching Put action.
  scale_s3_config_actions = [
    "s3:PutBucket*",
    "s3:DeleteBucketPolicy",
    "s3:PutLifecycleConfiguration",
    "s3:PutEncryptionConfiguration",
    "s3:PutAccelerateConfiguration",
    "s3:PutReplicationConfiguration",
    "s3:PutIntelligentTieringConfiguration",
    "s3:PutInventoryConfiguration",
    "s3:PutMetricsConfiguration",
    "s3:PutAnalyticsConfiguration",
  ]
}

# The RDS clusters managed in ../rds.tf (each has one instance,
# "<cluster>-instance-1"), and its custom cluster parameter group.
locals {
  scale_rds_clusters = [
    "scale-drupal-newsite",
    "scale-drupal-newsite-staging1",
    "scalereg",
    "mailman3",
  ]
  scale_rds_cluster_parameter_groups = ["scale-drupal"]

  rds_arn = "arn:aws:rds:us-east-1:${data.aws_caller_identity.current.account_id}"

  scale_rds_cluster_arns  = [for c in local.scale_rds_clusters : "${local.rds_arn}:cluster:${c}"]
  scale_rds_instance_arns = [for c in local.scale_rds_clusters : "${local.rds_arn}:db:${c}-instance-1"]
  scale_rds_cpg_arns      = [for g in local.scale_rds_cluster_parameter_groups : "${local.rds_arn}:cluster-pg:${g}"]
  # Parameter groups the clusters and instances may be pointed at.
  rds_assignable_pg_arns = concat(local.scale_rds_cpg_arns, [
    "${local.rds_arn}:cluster-pg:default.aurora-mysql8.0",
    "${local.rds_arn}:pg:default.aurora-mysql8.0",
  ])
}

# For each instance's root volume and primary network interface.
data "aws_instance" "scale" {
  for_each = toset(local.scale_instance_ids)

  instance_id = each.key
}

locals {
  ec2_arn = "arn:aws:ec2:us-east-1:${data.aws_caller_identity.current.account_id}"

  scale_ec2_arns = concat(
    [for id in local.scale_instance_ids : "${local.ec2_arn}:instance/${id}"],
    [for i in data.aws_instance.scale : "${local.ec2_arn}:volume/${one(i.root_block_device).volume_id}"],
    [for i in data.aws_instance.scale : "${local.ec2_arn}:network-interface/${i.network_interface_id}"],
    [for id in local.scale_security_group_ids : "${local.ec2_arn}:security-group/${id}"],
    [for id in local.scale_eip_allocation_ids : "${local.ec2_arn}:elastic-ip/${id}"],
  )

  # Changes to the above that would make them differ from ../ec2.tf. CI may
  # make these; admins may not (see the guardrail below). Creating,
  # terminating and releasing are deliberately not here: CI can't replace an
  # instance or EIP, and admins can't delete one.
  scale_ec2_config_actions = [
    "ec2:CreateTags",
    "ec2:DeleteTags",
    "ec2:ModifyInstanceAttribute",
    "ec2:ModifyInstanceMetadataOptions",
    "ec2:ModifyVolume",
    "ec2:ModifyNetworkInterfaceAttribute",
    "ec2:AuthorizeSecurityGroupIngress",
    "ec2:AuthorizeSecurityGroupEgress",
    "ec2:RevokeSecurityGroupIngress",
    "ec2:RevokeSecurityGroupEgress",
    "ec2:UpdateSecurityGroupRuleDescriptionsIngress",
    "ec2:UpdateSecurityGroupRuleDescriptionsEgress",
    "ec2:ModifySecurityGroupRules",
    "ec2:AssociateAddress",
    "ec2:DisassociateAddress",
  ]
}

locals {
  account_id = data.aws_caller_identity.current.account_id
  zone_arns  = [for z in data.aws_route53_zone.scale : z.arn]
  oidc       = "token.actions.githubusercontent.com"

  # The OIDC subjects each role trusts. Scheduled runs (the drift check) on
  # main identify as ref:refs/heads/main; only merged code runs there, and the
  # plan role is read-only.
  subjects = {
    plan = [
      "${local.github_subject_prefix}:pull_request",
      "${local.github_subject_prefix}:ref:refs/heads/main",
    ]
    production = ["${local.github_subject_prefix}:environment:production"]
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
      "ec2:Describe*",
      "rds:Describe*",
      "rds:ListTagsForResource",
    ]
    resources = ["*"]
  }

  # Bucket settings, not objects: no s3:Get* (it includes GetObject).
  # ListBucket is needed for HeadBucket; it lists object names only.
  statement {
    sid = "ScaleBucketSettings"
    actions = [
      "s3:ListBucket",
      "s3:GetBucket*",
      "s3:GetLifecycleConfiguration",
      "s3:GetEncryptionConfiguration",
      "s3:GetAccelerateConfiguration",
      "s3:GetReplicationConfiguration",
      "s3:GetIntelligentTieringConfiguration",
      "s3:GetInventoryConfiguration",
      "s3:GetMetricsConfiguration",
      "s3:GetAnalyticsConfiguration",
    ]
    resources = local.scale_s3_bucket_arns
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

  # Changing an instance type needs a stop and start.
  statement {
    sid       = "ScaleEc2"
    actions   = concat(local.scale_ec2_config_actions, ["ec2:StopInstances", "ec2:StartInstances"])
    resources = local.scale_ec2_arns
  }

  # No creating or deleting buckets, and nothing on objects.
  statement {
    sid       = "ScaleS3"
    actions   = local.scale_s3_config_actions
    resources = local.scale_s3_bucket_arns
  }

  # No creating or deleting: CI can't replace a database.
  statement {
    sid     = "ScaleRds"
    actions = ["rds:ModifyDBCluster", "rds:ModifyDBInstance"]
    resources = concat(
      local.scale_rds_cluster_arns,
      local.scale_rds_instance_arns,
      local.rds_assignable_pg_arns,
    )
  }

  statement {
    sid = "ScaleRdsTagsAndParams"
    actions = [
      "rds:AddTagsToResource",
      "rds:RemoveTagsFromResource",
      "rds:ModifyDBClusterParameterGroup",
      "rds:ResetDBClusterParameterGroup",
    ]
    resources = concat(
      local.scale_rds_cluster_arns,
      local.scale_rds_instance_arns,
      local.scale_rds_cpg_arns,
    )
  }

  # For enhanced monitoring (mailman3).
  statement {
    sid       = "RdsMonitoringRole"
    actions   = ["iam:PassRole"]
    resources = ["arn:aws:iam::${local.account_id}:role/rds-monitoring-role"]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["monitoring.rds.amazonaws.com"]
    }
  }
}

# --- Roles -------------------------------------------------------------------

resource "aws_iam_role" "plan" {
  name                 = "scale-tf-plan"
  description          = "GitHub Actions: terraform plan on PRs to ${local.repo}, and drift checks"
  assume_role_policy   = data.aws_iam_policy_document.trust["plan"].json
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
# break-glass procedure; see "Emergency changes" in the README.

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

  # Start, stop, reboot, snapshots and the like stay allowed: Terraform
  # doesn't track them, and admins need them for day-to-day ops.
  statement {
    sid    = "ScaleEc2ViaTerraformOnly"
    effect = "Deny"
    actions = concat(local.scale_ec2_config_actions, [
      "ec2:TerminateInstances",
      "ec2:DetachVolume",
      "ec2:DeleteSecurityGroup",
      "ec2:ReleaseAddress",
    ])
    resources = local.scale_ec2_arns
  }

  # Bucket settings and deleting the bucket. Objects are untouched: uploads,
  # downloads and deletes work as before.
  statement {
    sid       = "ScaleS3ViaTerraformOnly"
    effect    = "Deny"
    actions   = concat(local.scale_s3_config_actions, ["s3:DeleteBucket"])
    resources = local.scale_s3_bucket_arns
  }

  # ModifyDBCluster/ModifyDBInstance stay allowed: they're also how master
  # passwords are reset, and IAM can't tell that apart from a config change.
  # Config changes made that way show up as drift in the next plan. Reboot,
  # failover, start/stop and snapshots stay allowed too.
  statement {
    sid    = "ScaleRdsViaTerraformOnly"
    effect = "Deny"
    actions = [
      "rds:DeleteDBCluster",
      "rds:DeleteDBInstance",
      "rds:AddTagsToResource",
      "rds:RemoveTagsFromResource",
      "rds:ModifyDBClusterParameterGroup",
      "rds:ResetDBClusterParameterGroup",
      "rds:DeleteDBClusterParameterGroup",
    ]
    resources = concat(
      local.scale_rds_cluster_arns,
      local.scale_rds_instance_arns,
      local.scale_rds_cpg_arns,
    )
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

# --- State bucket --------------------------------------------------------------
#
# Holds the state for both this config and the main one. It's managed here,
# not in the main config, so CI can never change it.
#
# It holds this config's own state too, so it has to exist before
# `terraform init`: Terraform can manage it, but can't create it from scratch.
# It was made by hand and imported.
#
# The console guardrail above doesn't cover it: admins apply this config, so
# denying them changes here would block their own applies.

resource "aws_s3_bucket" "state" {
  bucket = local.state_bucket

  tags = {
    Purpose = "terraform-state"
  }

  lifecycle {
    prevent_destroy = true
  }
}

# Every earlier state is kept, so a bad apply or a corrupted state can be
# rolled back.
resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

# Old state versions are kept for a year after they're replaced, and the 10
# most recent are always kept, however old. Current state is never expired.
resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  # Must wait for versioning, or S3 may reject noncurrent-version rules.
  depends_on = [aws_s3_bucket_versioning.state]

  rule {
    id     = "expire-old-state-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days           = 365
      newer_noncurrent_versions = 10
    }

    # Each lock release deletes the .tflock object, which in a versioned
    # bucket leaves a delete marker. Once no versions remain under a marker,
    # remove it.
    expiration {
      expired_object_delete_marker = true
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
    bucket_key_enabled       = true
    blocked_encryption_types = ["SSE-C"]
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# These adopted the hand-made bucket. Once applied they are no-ops and can be
# deleted.

import {
  to = aws_s3_bucket.state
  id = "scaleconf-terraform-state"
}

import {
  to = aws_s3_bucket_versioning.state
  id = "scaleconf-terraform-state"
}

import {
  to = aws_s3_bucket_server_side_encryption_configuration.state
  id = "scaleconf-terraform-state"
}

import {
  to = aws_s3_bucket_public_access_block.state
  id = "scaleconf-terraform-state"
}

import {
  to = aws_s3_bucket_ownership_controls.state
  id = "scaleconf-terraform-state"
}
