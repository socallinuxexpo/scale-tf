#!/bin/bash
# Validate both root configs against their providers' schemas. Needs no AWS
# credentials and never touches state.
set -euo pipefail

# Everything to stdout: `sj lint` only shows a failing check's stdout, and
# Terraform and tflint report errors on stderr.
exec 2>&1

cd "$(dirname "$0")/.."

# A separate data dir: in the real .terraform/, Terraform would use the S3
# backend already configured there even with -backend=false. Relative to each
# config's directory, so it lands inside the (ignored) .terraform/.
export TF_DATA_DIR=.terraform/lint
# Share downloaded providers, so they're fetched once, not per data dir.
export TF_PLUGIN_CACHE_DIR="${TF_PLUGIN_CACHE_DIR:-$HOME/.terraform.d/plugin-cache}"
mkdir -p "$TF_PLUGIN_CACHE_DIR"

for dir in . bootstrap; do
  echo "== $dir"
  # -lockfile=readonly: never rewrite .terraform.lock.hcl from a lint run.
  terraform -chdir="$dir" init -backend=false -lockfile=readonly \
    -input=false >/dev/null
  terraform -chdir="$dir" validate
done
