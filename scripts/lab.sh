#!/usr/bin/env bash
# Only for the isolated lab. This script never destroys the separate bootstrap buckets.
set -euo pipefail
die() { echo "$1" >&2; exit 1; }
[[ $ACCOUNT =~ ^[0-9]{12}$ && $AWS_REGION == ap-northeast-1 ]] || die "Expected Tokyo sandbox and 12 digit account"
[[ $CAPACITY == 1 || $CAPACITY == 2 ]] || die "Choose 1 or 2 instances"
[[ -z $EXISTING_DIGEST || $EXISTING_DIGEST =~ ^[a-f0-9]{64}$ ]] || die "Invalid release digest"
case "$OPERATION" in
  plan) ;;
  deploy) [[ $CONFIRMATION == 'DEPLOY opsdesk-lab' ]] || die "Deployment not confirmed" ;;
  destroy) [[ $CONFIRMATION == 'DESTROY opsdesk-lab' && -z $EXISTING_DIGEST ]] || die "Destroy not confirmed or unexpected digest" ;;
  *) die "Unknown operation" ;;
esac
[[ $1 == check ]] && exit 0
[[ $1 == run ]] || die "Expected check or run"
[[ $(aws sts get-caller-identity --query Account --output text) == "$ACCOUNT" ]] || die "AWS account mismatch"
export TF_IN_AUTOMATION=1 TF_INPUT=0 TF_WORKSPACE=default
export TF_VAR_region="$AWS_REGION" TF_VAR_account_id="$ACCOUNT" TF_VAR_capacity="$CAPACITY"
state="opsdesk-state-$ACCOUNT-$AWS_REGION"
releases="opsdesk-releases-$ACCOUNT-$AWS_REGION"
aws s3api head-bucket --bucket "$state" --expected-bucket-owner "$ACCOUNT"
terraform init -reconfigure -lockfile=readonly -backend-config="bucket=$state" -backend-config="region=$AWS_REGION"
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
plan_args=()
if [[ $OPERATION == destroy ]]; then
  plan_args+=(-destroy)
  # The application may have failed to start, so outputs may not exist yet.
  TF_VAR_jar_sha256=$(printf '%064d' 0)
elif [[ -n $EXISTING_DIGEST ]]; then
  TF_VAR_jar_sha256="$EXISTING_DIGEST"
  aws s3api head-object --expected-bucket-owner "$ACCOUNT" --bucket "$releases" \
    --key "releases/$EXISTING_DIGEST.jar" >/dev/null
else
  TF_VAR_jar_sha256=$(sha256sum backend/target/opsdesk.jar | cut -d' ' -f1)
fi
export TF_VAR_jar_sha256
# Never publish state, credentials or a raw plan in public Actions logs.
if ! terraform plan -no-color -lock-timeout=3m "${plan_args[@]}" -out="$temp/lab.tfplan" >"$temp/plan.log"; then
  die "Plan failed. Review backend settings and permissions."
fi
terraform show -json "$temp/lab.tfplan" >"$temp/plan.json"
jq -r '.resource_changes[]? | select(.change.actions != ["no-op"]) | [.address, (.change.actions | join(","))] | @tsv' "$temp/plan.json"
[[ $OPERATION == plan ]] && exit 0
if [[ $OPERATION == deploy ]]; then
  if jq -e 'any(.resource_changes[]?; .type == "aws_db_instance" and (.change.actions | index("delete")) != null)' "$temp/plan.json" >/dev/null; then
    die "Refusing a database replacement. Review the plan and back up data."
  fi
  if [[ -z $EXISTING_DIGEST ]]; then
    aws s3api put-object --expected-bucket-owner "$ACCOUNT" --bucket "$releases" \
      --key "releases/$TF_VAR_jar_sha256.jar" --body backend/target/opsdesk.jar --checksum-algorithm SHA256 >/dev/null
  fi
fi
terraform apply -no-color -lock-timeout=3m "$temp/lab.tfplan" >"$temp/apply.log" || die "Apply failed. Check for billable resources."
if [[ $OPERATION == destroy ]]; then
  echo "Application stack removed. State, versions and JARs remain in the bootstrap buckets."
  exit 0
fi
base=$(terraform output -raw portal_url)
group=$(terraform output -raw asg_name)
target=$(terraform output -raw target_group_arn)
echo "Waiting for healthy targets and the requested release."
for attempt in {1..60}; do
  count=$(aws elbv2 describe-target-health --target-group-arn "$target" \
    --query "length(TargetHealthDescriptions[?TargetHealth.State=='healthy'])" --output text)
  refresh=$(aws autoscaling describe-instance-refreshes --auto-scaling-group-name "$group" \
    --max-records 1 --query 'InstanceRefreshes[0].Status' --output text)
  if [[ $count -ge $CAPACITY && ( $refresh == Successful || $refresh == None ) ]] &&
      curl -fsS --max-time 8 "$base/api/health" | jq -e --arg v "$TF_VAR_jar_sha256" '.status=="UP" and .version==$v' >/dev/null; then
    echo "Healthy release $TF_VAR_jar_sha256"
    exit 0
  fi
  sleep 15
done
die "Health check timed out. Check the ASG, logs and costs. This does not destroy resources."
