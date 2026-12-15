#!/bin/bash
# Run tflint, with the rules in .tflint.hcl, over both root configs (and the
# local module they call). Fetches the AWS ruleset on first use.
set -euo pipefail

# Everything to stdout: `sj lint` only shows a failing check's stdout, and
# Terraform and tflint report errors on stderr.
exec 2>&1

cd "$(dirname "$0")/.."

if ! command -v tflint >/dev/null; then
  echo "tflint is not installed: https://github.com/terraform-linters/tflint#installation" >&2
  exit 1
fi

config="$PWD/.tflint.hcl"
tflint --init --config "$config" >/dev/null
tflint --recursive --config "$config" "$@"
