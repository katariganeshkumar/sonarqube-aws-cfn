#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [[ -f .env ]]; then
  set -a
  # shellcheck disable=SC1091
  source .env
  set +a
fi

if [[ -f "$ROOT/env/github-runner.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  source "$ROOT/env/github-runner.env"
  set +a
fi

: "${AWS_REGION:?Set AWS_REGION in .env or environment}"
: "${CFN_TEMPLATE_BUCKET:?Set CFN_TEMPLATE_BUCKET in .env}"

GITHUB_RUNNERS_STACK_NAME="${GITHUB_RUNNERS_STACK_NAME:-github-runners-dev}"
PARAM_FILE="${GITHUB_RUNNERS_PARAMETERS:-parameters/github-runners.json}"
SOURCE_TEMPLATE="${GITHUB_RUNNERS_TEMPLATE:-SonarQube/stacks/github-runners-only.yaml}"
PACKAGED_TEMPLATE="${GITHUB_RUNNERS_PACKAGED:-SonarQube/stacks/packaged-github-runners-only.yaml}"

PARAM_PATH="$ROOT/$PARAM_FILE"
SOURCE_PATH="$ROOT/$SOURCE_TEMPLATE"
OUTPUT_PATH="$ROOT/$PACKAGED_TEMPLATE"

[[ -f "$SOURCE_PATH" ]] || { echo "Missing template: $SOURCE_PATH" >&2; exit 1; }
[[ -f "$PARAM_PATH" ]] || { echo "Missing parameters file: $PARAM_PATH" >&2; exit 1; }

mkdir -p "$(dirname "$OUTPUT_PATH")"

echo "Packaging $SOURCE_TEMPLATE to s3://$CFN_TEMPLATE_BUCKET ..."
aws cloudformation package \
  --region "$AWS_REGION" \
  --template-file "$SOURCE_PATH" \
  --s3-bucket "$CFN_TEMPLATE_BUCKET" \
  --output-template-file "$OUTPUT_PATH"

DEPLOY_OVERRIDES=()
while IFS= read -r line; do
  [[ -n "$line" ]] && DEPLOY_OVERRIDES+=( "$line" )
done < <(python3 -c "
import json, sys
with open(sys.argv[1], encoding='utf-8') as f:
    for p in json.load(f):
        if p.get('UsePreviousValue'):
            continue
        k = p.get('ParameterKey')
        if not k:
            continue
        v = p.get('ParameterValue', '')
        if v is None:
            v = ''
        print(f'{k}={v}')
" "$PARAM_PATH") || { echo "Failed to parse $PARAM_PATH (need python3)" >&2; exit 1; }

if [[ -n "${RUNNER_SUBNET_ID:-}" ]]; then
  DEPLOY_OVERRIDES+=( "RunnerSubnetId=$RUNNER_SUBNET_ID" )
fi
if [[ -n "${RUNNER_EC2_NAME:-}" ]]; then
  DEPLOY_OVERRIDES+=( "RunnerEc2Name=$RUNNER_EC2_NAME" )
fi

echo "Deploying stack '$GITHUB_RUNNERS_STACK_NAME' in $AWS_REGION ..."
aws cloudformation deploy \
  --region "$AWS_REGION" \
  --stack-name "$GITHUB_RUNNERS_STACK_NAME" \
  --template-file "$OUTPUT_PATH" \
  --capabilities CAPABILITY_IAM \
  --parameter-overrides "${DEPLOY_OVERRIDES[@]}"

echo "Done. Outputs:"
aws cloudformation describe-stacks \
  --region "$AWS_REGION" \
  --stack-name "$GITHUB_RUNNERS_STACK_NAME" \
  --query 'Stacks[0].Outputs' \
  --output table
