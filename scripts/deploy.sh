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

: "${AWS_REGION:?Set AWS_REGION in .env or environment}"
: "${STACK_NAME:?Set STACK_NAME in .env or environment}"
: "${CFN_TEMPLATE_BUCKET:?Set CFN_TEMPLATE_BUCKET in .env (S3 bucket for aws cloudformation package)}"

ENV_FILE_PARAMETERS="${ENV_FILE_PARAMETERS:-parameters/dev.json}"
SOURCE_TEMPLATE="${CFN_SOURCE_TEMPLATE:-SonarQube/stacks/dev-sonar-setup.yaml}"
PACKAGED_TEMPLATE="${CFN_PACKAGED_TEMPLATE:-SonarQube/stacks/packaged-dev-sonar-setup.yaml}"

PARAM_PATH="$ROOT/$ENV_FILE_PARAMETERS"
SOURCE_PATH="$ROOT/$SOURCE_TEMPLATE"
OUTPUT_PATH="$ROOT/$PACKAGED_TEMPLATE"

[[ -f "$SOURCE_PATH" ]] || { echo "Missing template: $SOURCE_PATH" >&2; exit 1; }
[[ -f "$PARAM_PATH" ]] || { echo "Missing parameters file: $PARAM_PATH" >&2; exit 1; }

mkdir -p "$(dirname "$OUTPUT_PATH")"

echo "Packaging nested templates to s3://$CFN_TEMPLATE_BUCKET ..."
aws cloudformation package \
  --region "$AWS_REGION" \
  --template-file "$SOURCE_PATH" \
  --s3-bucket "$CFN_TEMPLATE_BUCKET" \
  --output-template-file "$OUTPUT_PATH"

echo "Deploying stack '$STACK_NAME' in $AWS_REGION ..."
aws cloudformation deploy \
  --region "$AWS_REGION" \
  --stack-name "$STACK_NAME" \
  --template-file "$OUTPUT_PATH" \
  --capabilities CAPABILITY_IAM \
  --parameter-overrides "file://$PARAM_PATH"

echo "Done. Outputs:"
aws cloudformation describe-stacks \
  --region "$AWS_REGION" \
  --stack-name "$STACK_NAME" \
  --query 'Stacks[0].Outputs' \
  --output table
