#!/usr/bin/env bash
# Scenario 9: Terraform providers via network_mirror, a registry module via the terraform-module format,
# an unapproved module version refused.
#
# What it proves:
#   1. `terraform init` installs hashicorp/aws and hashicorp/random only from the Yardlock provider mirror
#      (direct installs excluded), with a .terraformrc generated in .state/ (token never in tracked files).
#   2. The module cloudposse/label/null is resolved through the module registry service of the feed (a `host` block
#      redirects registry.terraform.io's modules.v1 to Yardlock; the source in the code stays public).
#   3. validate and plan work offline-of-cloud (fake credentials, no apply, ever).
#   4. A module version that is not approved (0.24.1) is not listed: init fails, and `yardlock why` gives the way
#      to request it. Same for an unapproved provider version.
# Idempotent: approvals last 30d in sandbox; the refused versions are never requested.
# Terraform runs in the stack's clients image (macOS Terraform ignores SSL_CERT_FILE, see scenarios/infra-lib.sh).
source "$(dirname "$0")/../scripts/lib.sh"
source "$(dirname "$0")/infra-lib.sh"
ensure_cli
FEED=sandbox
TF=$DEMO_DIR/infra/terraform
W=$DEMO_STATE/terraform-scenario
mkdir -p "$W"; chmod 0700 "$W"

log "approvals (alice requests, sandbox auto-approves clean versions)"
ensure_approved terraform hashicorp/random 3.7.2 $FEED
ensure_approved terraform hashicorp/aws 6.2.0 $FEED
ensure_approved terraform-module cloudposse/label/null 0.25.0 $FEED

# CLI configuration with the token: generated here, outside the repo, mode 0600 (client-config/ has the template).
TOKEN=$(token alice)
umask 077
cat >"$W/terraformrc" <<RC
provider_installation {
  network_mirror { url = "$YARDLOCK_URL/$FEED/terraform/providers/" }
  direct { exclude = ["*/*"] }   # never fall back to the public registry
}
host "registry.terraform.io" {
  services = { "modules.v1" = "$YARDLOCK_URL/$FEED/terraform-module/v1/" }
}
credentials "$YARDLOCK_HOST" { token = "$TOKEN" }
credentials "registry.terraform.io" { token = "$TOKEN" }
RC
export TF_CLI_CONFIG_FILE="$W/terraformrc" TF_DATA_DIR="$W/data" TF_IN_AUTOMATION=1 TF_INPUT=0 TF_PLUGIN_CACHE_DIR=
export RUN_TOOL_ENV="TF_CLI_CONFIG_FILE TF_DATA_DIR TF_IN_AUTOMATION TF_INPUT"
rm -rf "$W/data"
tf() { run_tool "$CLIENTS_IMAGE" terraform "$@"; }

cd "$TF"
echo "--- terraform init (providers from the mirror, module from the module registry)"
tf init -no-color -lockfile=readonly | grep -E '^(Initializing|Downloading|- (Installing|Installed|Finding)|Terraform has been)' | sed 's# for label\.\.\.# for label#'
tf validate -no-color
echo "--- installed providers, from the lock file (hashes recorded: zh = archive, h1 = contents)"
grep -E '^provider|version +=|constraints' .terraform.lock.hcl
echo "--- terraform plan (fake credentials, nothing is applied)"
AWS_EC2_METADATA_DISABLED=true tf plan -no-color -out=/dev/null 2>&1 | grep -E 'Plan:|will be created|module.label|Error' || die "plan did not produce a plan"

echo "--- unapproved module version (0.24.1) is refused"
U="$W/unapproved"; rm -rf "$U"; mkdir -p "$U"; cp "$TF"/*.tf "$U/"
sed -i.bak 's/version = "0.25.0"/version = "0.24.1"/' "$U/main.tf"; rm -f "$U/main.tf.bak"
set +e
out=$(cd "$U" && TF_DATA_DIR="$W/data-unapproved" tf init -no-color 2>&1); rc=$?
set -e
echo "$out" | scrub | grep -E 'Error|no available version|version constraint|newest' | head -8
[ $rc -ne 0 ] || die "init with an unapproved module version succeeded"
echo "--- yardlock why"
as alice yardlock why terraform-module cloudposse/label/null 0.24.1 --feed $FEED | scrub

echo "--- unapproved provider version (hashicorp/random 3.7.1) is refused"
cp "$TF"/*.tf "$U/"; sed -i.bak 's/"3.7.2"/"3.7.1"/' "$U/versions.tf"; rm -f "$U/versions.tf.bak"
set +e
out=$(cd "$U" && TF_DATA_DIR="$W/data-unapproved" tf init -no-color 2>&1); rc=$?
set -e
echo "$out" | scrub | grep -E 'Error|provider|mirror|registry' | head -6
[ $rc -ne 0 ] || die "init with an unapproved provider version succeeded"
as alice yardlock why terraform hashicorp/random 3.7.1 --feed $FEED | scrub | head -3
echo "OK: scenario 9"
