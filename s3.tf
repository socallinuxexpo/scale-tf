# SCALE's S3 buckets and their bucket-level settings. Objects are not
# managed here.
#
# All of these were built in the console and imported (see the import blocks
# at the bottom). Other events' buckets, the CloudTrail and Terraform state
# buckets, and buckets owned by CloudFormation stacks are not managed here.
#
# None of these buckets has a bucket policy, versioning, CORS, website,
# logging, replication or tags. A setting with no resource below is unset in
# AWS too.

locals {
  s3_buckets = {
    "scale-ami-images" = {
      bucket_key    = true
      ownership     = "BucketOwnerEnforced"
      public_access = "unblocked"
    }
    "scale-drupal-backups" = {}
    "scale-drupal-static" = {
      bucket_key    = true
      ownership     = "BucketOwnerEnforced"
      public_access = "unblocked"
    }
    "scale-legacy-web" = {
      bucket_key    = true
      ownership     = "BucketOwnerPreferred"
      public_access = "unblocked"
    }
    "scale-listmonk-backups" = {
      bucket_key    = true
      ownership     = "BucketOwnerEnforced"
      public_access = "blocked"
    }
    "scale-mailman-backups" = {}
    "scale-packages"        = {}
    "scale-video" = {
      region = "us-west-2"
    }
    "scale16x-files" = {}
  }

  # Defaults: us-east-1, no S3 Bucket Key, and no ownership-controls or
  # public-access-block configuration at all (so object ACLs are honoured).
  s3 = {
    for name, b in local.s3_buckets : name => {
      region        = try(b.region, "us-east-1")
      bucket_key    = try(b.bucket_key, false)
      ownership     = try(b.ownership, null)
      public_access = try(b.public_access, null)
    }
  }
}

resource "aws_s3_bucket" "scale" {
  for_each = local.s3

  bucket = each.key
  region = each.value.region

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "scale" {
  for_each = local.s3

  bucket = aws_s3_bucket.scale[each.key].id
  region = each.value.region

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
    bucket_key_enabled       = each.value.bucket_key
    blocked_encryption_types = ["SSE-C"]
  }
}

resource "aws_s3_bucket_ownership_controls" "scale" {
  for_each = { for k, v in local.s3 : k => v if v.ownership != null }

  bucket = aws_s3_bucket.scale[each.key].id
  region = each.value.region

  rule {
    object_ownership = each.value.ownership
  }
}

# "unblocked" buckets have a public access block with every setting off,
# which is the same as having none: public access is up to ACLs and policy.
resource "aws_s3_bucket_public_access_block" "scale" {
  for_each = { for k, v in local.s3 : k => v if v.public_access != null }

  bucket = aws_s3_bucket.scale[each.key].id
  region = each.value.region

  block_public_acls       = each.value.public_access == "blocked"
  ignore_public_acls      = each.value.public_access == "blocked"
  block_public_policy     = each.value.public_access == "blocked"
  restrict_public_buckets = each.value.public_access == "blocked"
}

# --- Lifecycle rules -----------------------------------------------------------

# Backups move to Infrequent Access after 30 days and expire after 60.
resource "aws_s3_bucket_lifecycle_configuration" "drupal_backups" {
  bucket = aws_s3_bucket.scale["scale-drupal-backups"].id

  transition_default_minimum_object_size = "varies_by_storage_class"

  rule {
    id     = "Rule for the Entire Bucket"
    status = "Enabled"

    filter {
      prefix = ""
    }

    expiration {
      days = 60
    }
  }

  rule {
    id     = "Infrequent Access"
    status = "Enabled"

    filter {
      prefix = ""
    }

    transition {
      days          = 30
      storage_class = "STANDARD_IA"
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

# Backups move to Infrequent Access after 30 days and expire after 90.
resource "aws_s3_bucket_lifecycle_configuration" "mailman_backups" {
  bucket = aws_s3_bucket.scale["scale-mailman-backups"].id

  transition_default_minimum_object_size = "varies_by_storage_class"

  # No filter: this rule uses S3's older, filterless form, which applies to
  # the whole bucket.
  rule {
    id     = "Rule for the Entire Bucket"
    status = "Enabled"

    expiration {
      days = 90
    }

    transition {
      days          = 30
      storage_class = "STANDARD_IA"
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

# Video moves to Infrequent Access after 30 days. Nothing expires.
resource "aws_s3_bucket_lifecycle_configuration" "video" {
  bucket = aws_s3_bucket.scale["scale-video"].id
  region = "us-west-2"

  transition_default_minimum_object_size = "all_storage_classes_128K"

  rule {
    id     = "infrequent access"
    status = "Enabled"

    # Applies to the whole bucket. The empty expiration is how the console
    # saved it; it expires nothing.
    expiration {
      expired_object_delete_marker = false
    }

    transition {
      days          = 30
      storage_class = "STANDARD_IA"
    }
  }
}

# --- Imports -------------------------------------------------------------------
#
# These adopted the console-built resources. Once applied they are no-ops and
# can be deleted.

locals {
  # Import IDs for resources outside the provider's region need "@<region>".
  s3_import_id = {
    for k, v in local.s3 : k => v.region == "us-east-1" ? k : "${k}@${v.region}"
  }
}

import {
  for_each = local.s3
  to       = aws_s3_bucket.scale[each.key]
  id       = local.s3_import_id[each.key]
}

import {
  for_each = local.s3
  to       = aws_s3_bucket_server_side_encryption_configuration.scale[each.key]
  id       = local.s3_import_id[each.key]
}

import {
  for_each = { for k, v in local.s3 : k => v if v.ownership != null }
  to       = aws_s3_bucket_ownership_controls.scale[each.key]
  id       = local.s3_import_id[each.key]
}

import {
  for_each = { for k, v in local.s3 : k => v if v.public_access != null }
  to       = aws_s3_bucket_public_access_block.scale[each.key]
  id       = local.s3_import_id[each.key]
}

import {
  to = aws_s3_bucket_lifecycle_configuration.drupal_backups
  id = "scale-drupal-backups"
}

import {
  to = aws_s3_bucket_lifecycle_configuration.mailman_backups
  id = "scale-mailman-backups"
}

import {
  to = aws_s3_bucket_lifecycle_configuration.video
  id = "scale-video@us-west-2"
}
