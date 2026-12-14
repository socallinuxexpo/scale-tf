# scale-tf

[![terraform](https://github.com/socallinuxexpo/scale-tf/actions/workflows/terraform.yml/badge.svg)](https://github.com/socallinuxexpo/scale-tf/actions/workflows/terraform.yml)
[![lint](https://github.com/socallinuxexpo/scale-tf/actions/workflows/lint.yml/badge.svg)](https://github.com/socallinuxexpo/scale-tf/actions/workflows/lint.yml)

Terraform for SCALE's AWS account (`scaleconf`, us-east-1).

Currently managed:

* **DNS** for SCALE's six domains, socallinuxexpo.{org,com,net} and
  southerncalifornialinuxexpo.{org,com,net} (`dns_socallinuxexpo.tf`).
  All six always carry identical records, defined once.
* **DNSSEC**: signing for the same six domains, the KMS key behind it, and
  alarms for each (`dnssec.tf`). Signing only takes effect once a domain's
  DS record is at the registrar; `dnssec.tf` says how to get the values.
* **EC2** for SCALE's four instances (web, web staging, reg, lists), their
  Elastic IPs and security groups (`ec2.tf`). Root volumes and network
  interfaces are part of each instance. Key pairs are referenced by name, not
  managed.
* **S3**: the settings of SCALE's nine buckets (`s3.tf`): encryption,
  lifecycle rules, ownership controls and public access blocks. Not the
  objects in them.
* **RDS** for SCALE's four Aurora MySQL clusters (drupal, drupal staging,
  scalereg, mailman3), one instance each, plus their security
  groups and the `scale-drupal` parameter group (`rds.tf`). Engine versions
  and master passwords are deliberately left out; see the top of `rds.tf`.
  Changes apply in the next maintenance window.

The account also hosts zones for other events (LinuxFests, Texas Linux Fest,
SunSecCon, Cloud Native Days). Those are not SCALE's and are not managed here.

Everything else in the account (CloudFront, IAM, ...) is still
managed through the console for now.

## Setup

You need Terraform >= 1.10 and the AWS CLI v2. Sign in with your console
credentials:

```
aws login --profile scale      # region: us-east-1
export AWS_PROFILE=scale
terraform init
```

State is kept in the versioned `scaleconf-terraform-state` S3 bucket, with
S3-native locking, so several people can work on this safely. The bucket is
managed in `bootstrap/`, so CI can't change it.

## Making a DNS change

Edit `socallinuxexpo_records` in `dns_socallinuxexpo.tf`; the change applies
to all six domains. Each record is one entry, keyed `"<label> <TYPE>"`, with
`@` for the apex:

```hcl
"www A"      = { records = ["23.21.71.118"] }
"@ MX"       = { ttl = 3600, records = ["1 smtp.google.com"] }
"_dmarc TXT" = { records = ["v=DMARC1; p=quarantine; ..."] }
"@ A"        = { alias = { name = "d123.cloudfront.net", zone_id = "Z2FDTNDATAQYW2" } }
```

`ttl` defaults to 300. TXT values are written without surrounding quotes.

Then open a pull request. CI runs `terraform plan` and posts the result as a
comment on the PR; read it before merging. **Merging to `main` applies it.**

Editing SCALE's DNS in the console or CLI is blocked (see below). CI is the
only way in, except in an emergency.

To try a change locally first, `terraform plan` works with your own
credentials. Avoid running `terraform apply` by hand; let CI do it, so `main`
always matches what's live.

## CI

`.github/workflows/terraform.yml`:

* **Pull requests**: `plan`, posted as a PR comment. Logs in to AWS as the
  read-only `scale-tf-plan` role.
* **Push to `main`**: plans again and applies, as `scale-tf-apply`, in the
  `production` environment.
* **Every 6 hours (drift check)**: plans `main` against what's live, as the
  read-only `scale-tf-plan` role. If anything differs, say a change made in a
  console that the guardrail doesn't block, the run fails and shows the plan
  in its job summary. That turns `main` red, so main-branch-check (below)
  blocks PRs until it's resolved: either add the live change to the repo, or
  merge a PR that deliberately reverts it, with the override. If an apply
  ran at the same time, the run only warns, since it may have seen a
  half-finished apply; the next one checks again.
* **Manually** (Actions → terraform → Run workflow, on `main`): pick `drift`
  (the default) to run a drift check now, or `apply` to apply `main`, say
  after fixing drift or re-running a failed apply.

`.github/workflows/lint.yml`, on every PR and push to `main`. It runs
third-party tools, so it's a separate workflow with no AWS access, not part of
the plan job:

* **terraform**: `terraform fmt -check`, `validate` of both the main config
  and `bootstrap/`, and [tflint](https://github.com/terraform-linters/tflint)
  with the Terraform and AWS rulesets (configured in `.tflint.hcl`).
* **workflows**: [actionlint](https://github.com/rhysd/actionlint) and
  [zizmor](https://github.com/zizmorcore/zizmor) on `.github/workflows/`.

To run the same Terraform checks locally, use `sj lint`
([SugarJar](https://github.com/jaymzh/sugarjar); `sj spush` runs them before
pushing), or run them directly:

```
terraform fmt -recursive
scripts/validate.sh   # no AWS credentials needed
scripts/tflint.sh     # needs tflint installed
```

Tool versions are pinned in `lint.yml` (and the AWS ruleset's in
`.tflint.hcl`); Dependabot doesn't bump those, only the actions.

**PRs must come from a branch in this repo, not a fork.** GitHub never gives
fork PRs AWS credentials, so they can't be planned, and the plan check fails
on them with a message saying so. If you don't have push access, ask a
maintainer to push your branch.

Every PR also runs:

* **DCO Check**: every commit needs a `Signed-off-by:` line (`git commit -s`).
* **main-branch-check** (part of the terraform workflow, via
  [main-branch-check-action](https://github.com/jaymzh/main-branch-check-action)):
  fails if the last run on `main` (an apply or a drift check) failed, so
  nothing else merges while `main` and what's live disagree. If your PR is the fix, put
  `[ci override_main_branch_checks terraform]` in its description.
* **All checks pass**: a single check that waits for all the others.

Both roles are defined in `bootstrap/`, which CI never touches: it is applied
by hand by an admin, so no PR can widen what CI is allowed to do. The apply
role can only change SCALE's six hosted zones, the DNSSEC key, topic and
alarms, SCALE's EC2 instances, EIPs and security groups, SCALE's RDS clusters
and instances, and the settings of SCALE's S3 buckets (all listed in
`bootstrap/`). It can't create or terminate instances, release EIPs, create or
delete databases, or create or delete buckets, so a plan that wants to replace
one fails at apply rather than doing it. Neither role can read or write the
objects in SCALE's buckets. When this repo starts managing something new, add
the permissions in `bootstrap/` first.

### One-time setup

1. Create the `socallinuxexpo/scale-tf` repo on GitHub.
2. Apply the bootstrap, as an admin:
   `cd bootstrap && terraform init && terraform apply`
3. In the repo's settings, create an environment named `production` and
   limit its deployment branches to `main`. Optionally add required
   reviewers, so every apply needs a click.
4. Protect `main`: require PRs, and require the "All checks pass" check
   (which covers the others). Also require branches to be up to date before
   merging, so a PR's plan and main-branch check are never stale.

Zones, the DNSSEC KMS key, EC2 instances, EIPs, S3 buckets and RDS clusters
and instances have `prevent_destroy` set. Removing a domain is deliberately a
two-step job.

## Console changes are blocked

The `scale-dns-terraform-only` IAM policy, defined in `bootstrap/`, explicitly
denies changes to everything this repo manages: records, zones and DNSSEC on
SCALE's six domains, plus the DNSSEC key, alert topic and alarms. It also
denies changing the configuration of SCALE's EC2 instances, EIPs and security
groups (attributes, tags, rules, associations) and terminating or releasing
them. Starting, stopping, rebooting and snapshotting the instances is still
allowed. For SCALE's S3 buckets it denies changing their settings and
deleting them; uploading, downloading and deleting objects is unaffected. For
SCALE's databases it denies deleting them and changing their tags or the
`scale-drupal` parameter group, but not modifying them: that's also how master
passwords get reset, and IAM can't tell the two apart, so config changes made
in the console show up as drift in the next plan instead. (The policy's name
predates the EC2, S3 and RDS parts.) It's attached to the `admin` group, and
to `ilan` (who also has admin access
attached directly). An explicit deny beats `AdministratorAccess`, so admins
can still *see* everything in the console but can't change it. The CI apply
role isn't affected.

Other events' DNS zones in this account aren't covered.

### Emergency changes

If DNS, EC2, S3 settings or RDS must change faster than a PR can merge, or CI
itself is broken, any admin can detach the policy. Nothing stops admins from
editing IAM, so this is
a guardrail, not a lock.

1. Detach it from the admin group:

   ```
   aws iam detach-group-policy --group-name admin \
     --policy-arn arn:aws:iam::355993445259:policy/scale-dns-terraform-only
   ```

   Or in the console: IAM → User groups → admin → Permissions → select
   `scale-dns-terraform-only` → Remove.

   This lifts the block for **every** admin at once. If `ilan` is the one
   making the change, also detach it from their user:

   ```
   aws iam detach-user-policy --user-name ilan \
     --policy-arn arn:aws:iam::355993445259:policy/scale-dns-terraform-only
   ```

2. Make the change.
3. **Copy the change into a PR right away.** Until it's merged, the next
   apply on `main` will revert it.
4. Re-attach the policy by applying the bootstrap:

   ```
   cd bootstrap && terraform apply
   ```

The AWS root login is never affected by IAM policies; it's the last resort if
IAM itself is the problem.

## Not managed (on purpose)

* SOA and apex NS records, which Route 53 creates with each zone.
* DNS zones belonging to other events hosted in this account.
* Resources owned by CloudFormation stacks (Datadog, Sedai, Usage.ai).
* EC2 instances and databases for other events (`linuxfests-reg*`,
  `linuxfests-regdb`), and their EIP and security groups.
* The default VPC, its subnets and the default RDS subnet group, which other
  events share.
* EC2 key pairs, and EBS volumes not attached to a managed instance.
* Other events' S3 buckets (`linuxfests-*`, `www.linuxfests.org`,
  `www.socalsecuritysummit.org`) and the CloudTrail logs bucket.
