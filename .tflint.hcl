# tflint configuration, shared by the main config and bootstrap/ (CI runs
# tflint in each with --config pointing here). Run locally with:
#   tflint --init && tflint --recursive --config "$PWD/.tflint.hcl"

config {
  # Also lint the module in modules/route53-zone as it's called.
  call_module_type = "local"
}

# Terraform language rules: unused declarations, deprecated syntax, missing
# version constraints and the like.
plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

# AWS rules: invalid instance types, engine versions, regions and other
# values the provider only rejects at apply time.
plugin "aws" {
  enabled = true
  version = "0.50.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
