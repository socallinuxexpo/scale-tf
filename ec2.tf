# SCALE's EC2 instances, their Elastic IPs and security groups.
#
# All of these were built in the console and imported (see the import blocks
# at the bottom). Instances for other events in this account (linuxfests-reg*)
# are not SCALE's and are not managed here.
#
# Many instance arguments (ami, subnet, key_name, ...) force a new instance if
# changed. Instances and EIPs have prevent_destroy set, and CI's apply role
# cannot create or terminate instances or release EIPs, so a plan that wants
# to replace one fails instead of doing it. Read the plan.
#
# Key pairs are referenced by name only: they are personal and not managed.

locals {
  # The only VPC in the account (the default one).
  vpc_id = "vpc-07b84e60"

  # Each security group allows TCP on these ports from anywhere (IPv4 and
  # IPv6), and all traffic out.
  security_groups = {
    "scale-web" = {
      description = "SCALE web services"
      tcp_ports   = [22, 80, 443]
    }
    "scale-scalereg" = {
      description = "scale-scalereg"
      tcp_ports   = [22, 80, 443]
    }
    "scale-lists" = {
      description = "scale list server"
      tcp_ports   = [22, 25, 80, 443]
    }
  }

  instances = {
    "scale-web-centos10" = {
      instance_type  = "m5a.large"
      ami            = "ami-0295aae70ff5e0fcc"
      subnet_id      = "subnet-b4a0c3ec" # us-east-1a
      key_name       = "scale-phil-root-key"
      security_group = "scale-web"
      root_size      = 50
      root_type      = "gp3"
      eip            = true
      no_terminate   = false
    }
    "scale-web-centos10-staging" = {
      instance_type  = "m5a.large"
      ami            = "ami-0079505928ec3d7eb"
      subnet_id      = "subnet-b4a0c3ec" # us-east-1a
      key_name       = "ilan2025"
      security_group = "scale-web"
      root_size      = 50
      root_type      = "gp3"
      eip            = false
      no_terminate   = false
    }
    "scale-reg-centos10" = {
      instance_type  = "m5a.large"
      ami            = "ami-01adeebefbdccd15b"
      subnet_id      = "subnet-b4a0c3ec" # us-east-1a
      key_name       = "scale-phil-root-key"
      security_group = "scale-scalereg"
      root_size      = 25
      root_type      = "gp2"
      eip            = true
      no_terminate   = true
    }
    "scale-lists-centos9" = {
      instance_type  = "t3.medium"
      ami            = "ami-08f2fe20b72b2ffa7"
      subnet_id      = "subnet-41244c24" # us-east-1b
      key_name       = "scale-phil-root-key"
      security_group = "scale-lists"
      root_size      = 20
      root_type      = "gp3"
      eip            = true
      no_terminate   = true
    }
  }

  eip_instances = { for k, v in local.instances : k => v if v.eip }
}

resource "aws_security_group" "scale" {
  for_each = local.security_groups

  name        = each.key
  description = each.value.description
  vpc_id      = local.vpc_id

  dynamic "ingress" {
    for_each = each.value.tcp_ports
    content {
      protocol         = "tcp"
      from_port        = ingress.value
      to_port          = ingress.value
      cidr_blocks      = ["0.0.0.0/0"]
      ipv6_cidr_blocks = ["::/0"]
    }
  }

  egress {
    protocol         = "-1"
    from_port        = 0
    to_port          = 0
    cidr_blocks      = ["0.0.0.0/0"]
    ipv6_cidr_blocks = ["::/0"]
  }
}

resource "aws_instance" "scale" {
  for_each = local.instances

  ami                     = each.value.ami
  instance_type           = each.value.instance_type
  subnet_id               = each.value.subnet_id
  key_name                = each.value.key_name
  vpc_security_group_ids  = [aws_security_group.scale[each.value.security_group].id]
  disable_api_termination = each.value.no_terminate
  ebs_optimized           = true

  root_block_device {
    volume_size           = each.value.root_size
    volume_type           = each.value.root_type
    delete_on_termination = true
    encrypted             = false
  }

  # IMDSv1 is still allowed, as these were built. Requiring IMDSv2
  # (http_tokens = "required") is a worthwhile follow-up once each host has
  # been checked for anything still using v1.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "optional"
    http_put_response_hop_limit = 1
  }

  tags = {
    Name  = each.key
    owner = "SCALE"
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_eip" "scale" {
  for_each = local.eip_instances

  domain = "vpc"

  tags = {
    Name = each.key
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_eip_association" "scale" {
  for_each = local.eip_instances

  allocation_id = aws_eip.scale[each.key].allocation_id
  instance_id   = aws_instance.scale[each.key].id
}

# --- Imports -------------------------------------------------------------------
#
# These adopted the console-built resources. Once applied they are no-ops and
# can be deleted.

import {
  for_each = {
    "scale-web"      = "sg-0ca44a0a49d8326fb"
    "scale-scalereg" = "sg-0c61df5487f85dd0a"
    "scale-lists"    = "sg-0bdf33e6b57b5daf0"
  }
  to = aws_security_group.scale[each.key]
  id = each.value
}

import {
  for_each = {
    "scale-web-centos10"         = "i-0c1307b7c23540cc1"
    "scale-web-centos10-staging" = "i-06a3119512aa64b28"
    "scale-reg-centos10"         = "i-04af2a977339ac9e4"
    "scale-lists-centos9"        = "i-03bd05ea400e7bf35"
  }
  to = aws_instance.scale[each.key]
  id = each.value
}

import {
  for_each = {
    "scale-web-centos10"  = "eipalloc-088a1fa72adef14a2" # 23.21.71.118
    "scale-reg-centos10"  = "eipalloc-0b28b9d663818cdaa" # 3.231.139.43
    "scale-lists-centos9" = "eipalloc-037183eab67108a29" # 52.73.170.245
  }
  to = aws_eip.scale[each.key]
  id = each.value
}

import {
  for_each = {
    "scale-web-centos10"  = "eipassoc-0d46a84f4f98be134"
    "scale-reg-centos10"  = "eipassoc-01bd895f8c69ee15c"
    "scale-lists-centos9" = "eipassoc-0d3b3a61c143b50b4"
  }
  to = aws_eip_association.scale[each.key]
  id = each.value
}
