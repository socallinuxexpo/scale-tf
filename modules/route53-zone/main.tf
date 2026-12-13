# One Route 53 public hosted zone and all of its records.
#
# Records are keyed "<label> <TYPE>", where <label> is relative to the zone
# ("@" for the apex), e.g. "www A", "_dmarc TXT", "@ MX".
#
# The zone's SOA and apex NS records are created by Route 53 itself and are
# deliberately not managed here.

resource "aws_route53_zone" "this" {
  name    = var.name
  comment = var.comment

  lifecycle {
    prevent_destroy = true
  }
}

locals {
  records = {
    for k, v in var.records : k => merge(v, {
      label = split(" ", k)[0]
      type  = split(" ", k)[1]
    })
  }
}

resource "aws_route53_record" "this" {
  for_each = local.records

  zone_id = aws_route53_zone.this.zone_id
  name    = each.value.label == "@" ? var.name : "${each.value.label}.${var.name}"
  type    = each.value.type
  ttl     = each.value.alias == null ? each.value.ttl : null
  records = each.value.alias == null ? each.value.records : null

  dynamic "alias" {
    for_each = each.value.alias == null ? [] : [each.value.alias]
    content {
      name                   = alias.value.name
      zone_id                = coalesce(alias.value.zone_id, aws_route53_zone.this.zone_id)
      evaluate_target_health = alias.value.evaluate_target_health
    }
  }
}
