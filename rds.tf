# SCALE's Aurora MySQL databases (Serverless v2), one instance each, and their
# security groups and parameter group.
#
# All of these were built in the console and imported (see the import blocks
# at the bottom). linuxfests-regdb is not SCALE's and is not managed here.
#
# Not in this config, on purpose:
#   * engine_version: auto minor version upgrades are on, so a pinned version
#     would become a failed "downgrade" the first time AWS patches a cluster.
#   * master passwords: they'd land in state. Reset them in the console.
#   * the subnet group: the default one, shared with other events' databases.
#
# Changes apply in the next maintenance window, not immediately (Terraform's
# apply_immediately defaults to false, like the console).

locals {
  rds_clusters = {
    "scale-drupal-newsite" = {
      database_name       = null
      parameter_group     = "scale-drupal"
      security_groups     = ["drupal-db"]
      backup_retention    = 1
      backup_window       = "08:49-09:19"
      maintenance_window  = "thu:07:18-thu:07:48"
      encrypted           = true
      deletion_protection = true
      copy_tags           = true
      min_acu             = 1
      max_acu             = 64
      auto_pause          = null
      extended_support    = false
      instance = {
        maintenance_window = "sun:05:46-sun:06:16"
      }
    }
    "scale-drupal-newsite-staging1" = {
      database_name       = null
      parameter_group     = "default.aurora-mysql8.0"
      security_groups     = ["drupal-db"]
      backup_retention    = 1
      backup_window       = "05:15-05:45"
      maintenance_window  = "mon:09:47-mon:10:17"
      encrypted           = true
      deletion_protection = false
      copy_tags           = true
      min_acu             = 0
      max_acu             = 16
      auto_pause          = 300
      extended_support    = false
      instance = {
        maintenance_window = "thu:05:16-thu:05:46"
      }
    }
    "scalereg" = {
      database_name       = "scalereg"
      parameter_group     = "default.aurora-mysql8.0"
      security_groups     = ["scalereg-db"]
      backup_retention    = 15
      backup_window       = "04:35-05:05"
      maintenance_window  = "thu:06:06-thu:06:36"
      encrypted           = true
      deletion_protection = true
      copy_tags           = true
      min_acu             = 0.5
      max_acu             = 16
      auto_pause          = null
      extended_support    = true
      instance = {
        maintenance_window = "sun:04:55-sun:05:25"
      }
    }
    "mailman3" = {
      database_name       = null
      parameter_group     = "default.aurora-mysql8.0"
      security_groups     = ["mailman3-db"]
      backup_retention    = 1
      backup_window       = "03:50-04:20"
      maintenance_window  = "wed:07:33-wed:08:03"
      encrypted           = true
      deletion_protection = true
      copy_tags           = true
      min_acu             = 0.5
      max_acu             = 16
      auto_pause          = null
      extended_support    = false
      instance = {
        maintenance_window = "sun:03:12-sun:03:42"
        # Enhanced monitoring and Performance Insights.
        monitoring = true
      }
    }
  }

  # Each allows MySQL in from one security group, and all traffic out.
  rds_security_groups = {
    "drupal-db" = {
      description = "Created by RDS management console"
      from_sg     = aws_security_group.scale["scale-web"].id
      from_desc   = "scale-web"
    }
    "scalereg-db" = {
      description = "Created by RDS management console"
      from_sg     = aws_security_group.scale["scale-scalereg"].id
      from_desc   = "scale-reg to db"
    }
    "mailman3-db" = {
      description = "mysql access to db from lists"
      from_sg     = aws_security_group.scale["scale-lists"].id
      from_desc   = "scale-lists"
    }
  }
}

resource "aws_security_group" "rds" {
  for_each = local.rds_security_groups

  name        = each.key
  description = each.value.description
  vpc_id      = local.vpc_id

  ingress {
    protocol        = "tcp"
    from_port       = 3306
    to_port         = 3306
    security_groups = [each.value.from_sg]
    description     = each.value.from_desc
  }

  egress {
    protocol         = "-1"
    from_port        = 0
    to_port          = 0
    cidr_blocks      = ["0.0.0.0/0"]
    ipv6_cidr_blocks = ["::/0"]
  }
}

resource "aws_rds_cluster_parameter_group" "scale_drupal" {
  name        = "scale-drupal"
  family      = "aurora-mysql8.0"
  description = "scale-drupal"

  parameter {
    name         = "binlog_format"
    value        = "MIXED"
    apply_method = "pending-reboot"
  }

  parameter {
    name  = "tls_version"
    value = "TLSv1.2,TLSv1.3"
  }
}

resource "aws_rds_cluster" "scale" {
  for_each = local.rds_clusters

  cluster_identifier = each.key
  engine             = "aurora-mysql"
  engine_mode        = "provisioned"
  database_name      = each.value.database_name
  master_username    = "admin"
  port               = 3306

  db_subnet_group_name            = "default-vpc-07b84e60"
  db_cluster_parameter_group_name = each.value.parameter_group
  vpc_security_group_ids          = [for sg in each.value.security_groups : aws_security_group.rds[sg].id]

  backup_retention_period      = each.value.backup_retention
  preferred_backup_window      = each.value.backup_window
  preferred_maintenance_window = each.value.maintenance_window
  copy_tags_to_snapshot        = each.value.copy_tags
  deletion_protection          = each.value.deletion_protection
  storage_encrypted            = each.value.encrypted
  engine_lifecycle_support     = each.value.extended_support ? "open-source-rds-extended-support" : "open-source-rds-extended-support-disabled"

  # Mirrors the instance's setting, which is what actually controls it.
  performance_insights_enabled = try(each.value.instance.monitoring, false) ? true : null

  serverlessv2_scaling_configuration {
    min_capacity             = each.value.min_acu
    max_capacity             = each.value.max_acu
    seconds_until_auto_pause = each.value.auto_pause
  }

  tags = {
    owner = "SCALE"
  }

  lifecycle {
    prevent_destroy = true
    # Imported as null; setting them would send a needless ModifyDBCluster
    # (and global write forwarding is invalid outside a global database).
    ignore_changes = [enable_global_write_forwarding, enable_local_write_forwarding]
  }

  depends_on = [aws_rds_cluster_parameter_group.scale_drupal]
}

resource "aws_rds_cluster_instance" "scale" {
  for_each = local.rds_clusters

  identifier          = "${each.key}-instance-1"
  cluster_identifier  = aws_rds_cluster.scale[each.key].id
  engine              = "aurora-mysql"
  instance_class      = "db.serverless"
  publicly_accessible = false

  db_parameter_group_name      = "default.aurora-mysql8.0"
  ca_cert_identifier           = "rds-ca-rsa4096-g1"
  preferred_maintenance_window = each.value.instance.maintenance_window
  auto_minor_version_upgrade   = true
  promotion_tier               = 1

  monitoring_interval                   = try(each.value.instance.monitoring, false) ? 60 : 0
  monitoring_role_arn                   = try(each.value.instance.monitoring, false) ? "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/rds-monitoring-role" : null
  performance_insights_enabled          = try(each.value.instance.monitoring, false)
  performance_insights_retention_period = try(each.value.instance.monitoring, false) ? 7 : null

  lifecycle {
    prevent_destroy = true
  }
}

# --- Imports -------------------------------------------------------------------
#
# These adopted the console-built resources. Once applied they are no-ops and
# can be deleted.

import {
  for_each = {
    "drupal-db"   = "sg-0ad81110d226d3b64"
    "scalereg-db" = "sg-0a2997377acf9310e"
    "mailman3-db" = "sg-04f399a55724a9fa3"
  }
  to = aws_security_group.rds[each.key]
  id = each.value
}

import {
  to = aws_rds_cluster_parameter_group.scale_drupal
  id = "scale-drupal"
}

import {
  for_each = local.rds_clusters
  to       = aws_rds_cluster.scale[each.key]
  id       = each.key
}

import {
  for_each = local.rds_clusters
  to       = aws_rds_cluster_instance.scale[each.key]
  id       = "${each.key}-instance-1"
}
