# SCALE's six domains are the same site and always carry identical records:
# edit the shared set below and every domain gets the change.

locals {
  socallinuxexpo_domains = toset([
    "socallinuxexpo.org",
    "socallinuxexpo.com",
    "socallinuxexpo.net",
    "southerncalifornialinuxexpo.org",
    "southerncalifornialinuxexpo.com",
    "southerncalifornialinuxexpo.net",
  ])

  # SSHFP: host key fingerprints, so `ssh -o VerifyHostKeyDNS=yes` can verify
  # hosts via DNSSEC. Format "<algorithm> <hash type> <fingerprint>":
  # 1 = RSA, 2 = SHA-256. To generate, on the host:
  #   ssh-keygen -r NAME -f /etc/ssh/ssh_host_rsa_key.pub
  # (use the "1 2" line). There's no SSHFP algorithm for mldsa44-ed25519 yet.
  socallinuxexpo_records = {
    "@ A" = {
      records = [
        "151.101.1.55",
        "151.101.65.55",
        "151.101.129.55",
        "151.101.193.55",
      ]
    }
    "@ AAAA" = {
      records = [
        "2a04:4e42::311",
        "2a04:4e42:200::311",
        "2a04:4e42:400::311",
        "2a04:4e42:600::311",
      ]
    }
    "@ MX" = {
      records = [
        "1 ASPMX.L.GOOGLE.COM.",
        "5 ALT1.ASPMX.L.GOOGLE.COM.",
        "5 ALT2.ASPMX.L.GOOGLE.COM.",
        "10 ASPMX2.GOOGLEMAIL.COM.",
        "10 ASPMX3.GOOGLEMAIL.COM.",
      ]
    }
    "@ TXT" = {
      ttl = 60
      records = [
        "v=spf1 include:_spf.google.com include:mailgun.org include:pp._spf.paypal.com ~all",
        "_globalsign-domain-verification=OFlRsOmW1e-DddCoc5wa_aq2gpHcL7e710UgPBjCta",
      ]
    }
    "4fhbmgft2rys CNAME" = { ttl = 60, records = ["gv-5ucsaoee2l4ify.dv.googlehosted.com"] }
    "booths A"           = { records = ["206.189.233.225"] }
    "em955060 CNAME"     = { records = ["return.smtp2go.net."] }
    "email CNAME"        = { records = ["mailgun.org"] }
    "feeds CNAME"        = { ttl = 3600, records = ["null.feedproxy.ghs.google.com."] }
    "gmail._domainkey TXT" = {
      records = [
        "v=DKIM1; k=rsa; p=MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCHmdDmZALEJ23c0XiFAddgEmZIaIOGUaWZ1tskAo5x5m76rqMRyARCT/rPPqDn0DHxCx2mvdd2s7itazZ3uRgkZzz0jxwV//6JnQk/II+VxNam2sUBNddh6d505GbQKG6BF4skJ9K+cc5nsCRd9Vejgn6iqKC3ZUQZt4j2fHZVwQIDAQAB",
      ]
    }
    "google._domainkey TXT" = {
      ttl = 3600
      records = [
        "v=DKIM1; k=rsa; p=MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAqyFMZwDrNjPuXeTDUVR5mnsrh/cK6RyjcYp0lC4UOTpEdcqu+Bt0pNw1Dq2LYEAbzdAk0ffnVR7qgwE4AlyqxAIfc45DYriXQ6BB2zTKUcqOTT5WOTQRv8teF4CQyzmd6OF3tXaMK21pVnVG7eVXu44FIsE4TQYTpH/axlj1p9119RmNSbHfFJEfcbRs6qRHL\" \"GnpfNxtZLoVjf5KikfHKfQFYjtZHQsC43sATmcVEsesj/Xih3e/wQ2mXx1/u7wDQawk1Rs/7ORV8VfEYVEAQWcoJ4Ec0XS5Q0kY1UW2uqytlqAYbVtuYSOoKCQJ1ykeH5YKH/uGXjmOjoVOkgdSVwIDAQAB",
      ]
    }
    "gvekrzn2wjbd CNAME" = { ttl = 3600, records = ["gv-atkfixrdalxfdz.dv.googlehosted.com."] }
    "jg5uqz5onam7 CNAME" = { ttl = 3600, records = ["gv-isydihgzzmtlnj.dv.googlehosted.com."] }
    "krs._domainkey TXT" = {
      records = [
        "k=rsa; p=MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQCy4ZYJxzeFa9ZP8kBq8pxo2nMwjzza7o2UbRkRRtnJcr8Z2HwU9rULJ9tb+IYnBoTz+INwDNsMun1ZoNaj+GRr/Io8tLm5yAu1TIQsuINeB+hJeZRoVmArZEQUQb0r/cK6WO1OBOP0VU5hwzu2NbJxZ9bLpkU+7hECZoBYuFxATQIDAQAB",
      ]
    }
    "link CNAME"  = { records = ["track.smtp2go.net"] }
    "lists A"     = { records = ["52.73.170.245"] }
    "lists AAAA"  = { records = ["2600:1f18:1a34:e402:2eef:927e:e25b:2215"] }
    "lists SSHFP" = { records = ["1 2 5fda256f6c413c5f1909a2dd0507858664d665e9b577ba8de5a3b50139fa0e65"] }
    "lists TXT"   = { ttl = 60, records = ["v=spf1 a ip4:3.91.25.204 -all"] }
    "mail TXT"    = { ttl = 3600, records = ["v=spf1 a -all"] }
    "mg2026._domainkey TXT" = {
      records = [
        "k=rsa; p=MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAv7nfIx51lcHaEvjyFqexHZQBFnvTkLTKbpIdI6NI3wQjMIZNQC2bxLwmi3Ufcn/TSMoJJ8jsrClPfH9fa4HgZS/qa99CSli9sKJlWjIGsyM12NnjB2t0W0o+agEflRY7ysCYcRRRoJUkdzhiT8vK/Zb8u5Zhs1YHTQMfNYtU65lB+R3AlQGS4MZt5UQLDoddftE2S\" \"gjbLqXxtBpXJApJzYsjNr5TjH/975UxCSJkty8YojWLENaGU4hL3nYDdPPQjFbpwZYS7Y912hFE2Vw17g1syXsNb/us5dKxc8cxOdh7U9ef9oDi1TFgoZ7n6IXA4mXI10Ny8NCKW34s5rcuyQIDAQAB",
      ]
    }
    "prod A"                   = { records = ["52.201.132.206"] }
    "reg A"                    = { records = ["3.231.139.43"] }
    "reg AAAA"                 = { records = ["2600:1f18:1a34:e405:8d57:c5fd:7a6c:c57c"] }
    "reg SSHFP"                = { records = ["1 2 be5b83df7190a6c87c0ef5ee0235b876034c6d5a692d9f982a6ed50ffdc739df"] }
    "register CNAME"           = { records = ["reg.socallinuxexpo.org"] }
    "s955060._domainkey CNAME" = { records = ["dkim.smtp2go.net"] }
    "scale-web-origin A"       = { records = ["23.21.71.118"] }
    "scale-web-origin AAAA"    = { records = ["2600:1f18:1a34:e405:d8b0:f8bb:486:7b23"] }
    "scale-web-origin SSHFP"   = { records = ["1 2 e2120a346de5861faaf9d6ffc5ec19936265f73d040740b612df85ed9c9a4c11"] }
    "www A" = {
      ttl = 60
      records = [
        "151.101.1.55",
        "151.101.65.55",
        "151.101.129.55",
        "151.101.193.55",
      ]
    }
    "www AAAA" = {
      ttl = 60
      records = [
        "2a04:4e42::311",
        "2a04:4e42:200::311",
        "2a04:4e42:400::311",
        "2a04:4e42:600::311",
      ]
    }
    "www-prod CNAME"    = { records = ["scale-web-origin.socallinuxexpo.org"] }
    "www-staging A"     = { records = ["13.221.189.107"] }
    "www-staging AAAA"  = { records = ["2600:1f18:1a34:e405:6d13:8c4b:565b:ea38"] }
    "www-staging SSHFP" = { records = ["1 2 238ca098c6683e40865d1c5db92bfaa31ec8329bb125efdce8a14f65d1e4c3c5"] }
    "_dmarc TXT" = {
      ttl = 3600
      records = [
        "v=DMARC1; p=quarantine; pct=100; fo=1; ri=3600; adkim=s; aspf=s; rua=mailto:c64b0f36@dmarc.mailgun.org,mailto:d5ad81e9@inbox.ondmarc.com,mailto:pi3ti8fx@ag.dmarcian.com; ruf=mailto:c64b0f36@dmarc.mailgun.org,mailto:d5ad81e9@inbox.ondmarc.com;",
      ]
    }
    "_acme-challenge CNAME" = { records = ["cva6vv4l17jp3og8wh.fastly-validations.com."] }
  }
}

module "socallinuxexpo" {
  source   = "./modules/route53-zone"
  for_each = local.socallinuxexpo_domains

  name    = each.key
  records = local.socallinuxexpo_records
}
