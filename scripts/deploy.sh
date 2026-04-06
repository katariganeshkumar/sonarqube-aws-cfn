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

# aws cloudformation deploy --parameter-overrides accepts only Key=Value when mixing with env overrides;
# file:// is rejected in that case (CLI: "must be of format Key=Value").
DEPLOY_OVERRIDES=()
while IFS= read -r line; do
  [[ -n "$line" ]] && DEPLOY_OVERRIDES+=( "$line" )
done < <(python3 -c "
import json, sys
path = sys.argv[1]
with open(path, encoding='utf-8') as f:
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
" "$PARAM_PATH") || { echo "Failed to parse parameters JSON (need python3): $PARAM_PATH" >&2; exit 1; }

# GitHub runners use stack github-runners-only (see tail of this script). Do not merge runner token into the main stack.

echo "Deploying stack '$STACK_NAME' in $AWS_REGION ..."
aws cloudformation deploy \
  --region "$AWS_REGION" \
  --stack-name "$STACK_NAME" \
  --template-file "$OUTPUT_PATH" \
  --capabilities CAPABILITY_IAM \
  --parameter-overrides "${DEPLOY_OVERRIDES[@]}"

echo "Done. Main stack outputs:"
aws cloudformation describe-stacks \
  --region "$AWS_REGION" \
  --stack-name "$STACK_NAME" \
  --query 'Stacks[0].Outputs' \
  --output table

if [[ "${SKIP_GITHUB_RUNNERS_DEPLOY:-}" == "true" ]]; then
  echo ""
  echo "Skipping GitHub runners stack (SKIP_GITHUB_RUNNERS_DEPLOY=true)."
else
  echo ""
  echo "GitHub runners stack (github-runners-only) ..."
  # shellcheck disable=SC1091
  bash "$ROOT/scripts/deploy-github-runners.sh"
fi
