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

DEPLOY_OVERRIDES=( "file://$PARAM_PATH" )

# Optional: env/github-runner.env (see env/github-runner.env.example) — values override the JSON file.
if [[ -n "${ENABLE_GITHUB_RUNNERS:-}" ]]; then
  DEPLOY_OVERRIDES+=( "EnableGitHubRunners=$ENABLE_GITHUB_RUNNERS" )
fi
if [[ -n "${RUNNER_SUBNET_IDS:-}" ]]; then
  DEPLOY_OVERRIDES+=( "RunnerSubnetIds=$RUNNER_SUBNET_IDS" )
fi
if [[ -n "${GITHUB_REPOSITORY_URL:-}" ]]; then
  DEPLOY_OVERRIDES+=( "GitHubRepositoryUrl=$GITHUB_REPOSITORY_URL" )
fi
if [[ -n "${GITHUB_RUNNER_REGISTRATION_TOKEN:-}" ]]; then
  DEPLOY_OVERRIDES+=( "GitHubRunnerRegistrationToken=$GITHUB_RUNNER_REGISTRATION_TOKEN" )
fi
if [[ -n "${GITHUB_RUNNER_INSTANCE_COUNT:-}" ]]; then
  DEPLOY_OVERRIDES+=( "GitHubRunnerInstanceCount=$GITHUB_RUNNER_INSTANCE_COUNT" )
fi
if [[ -n "${GITHUB_RUNNER_INSTANCE_TYPE:-}" ]]; then
  DEPLOY_OVERRIDES+=( "GitHubRunnerInstanceType=$GITHUB_RUNNER_INSTANCE_TYPE" )
fi
if [[ -n "${GITHUB_RUNNER_LABELS:-}" ]]; then
  DEPLOY_OVERRIDES+=( "GitHubRunnerLabels=$GITHUB_RUNNER_LABELS" )
fi
if [[ -n "${GITHUB_RUNNER_NAME_PREFIX:-}" ]]; then
  DEPLOY_OVERRIDES+=( "GitHubRunnerNamePrefix=$GITHUB_RUNNER_NAME_PREFIX" )
fi
if [[ -n "${GITHUB_RUNNER_VERSION:-}" ]]; then
  DEPLOY_OVERRIDES+=( "GitHubRunnerVersion=$GITHUB_RUNNER_VERSION" )
fi

echo "Deploying stack '$STACK_NAME' in $AWS_REGION ..."
aws cloudformation deploy \
  --region "$AWS_REGION" \
  --stack-name "$STACK_NAME" \
  --template-file "$OUTPUT_PATH" \
  --capabilities CAPABILITY_IAM \
  --parameter-overrides "${DEPLOY_OVERRIDES[@]}"

echo "Done. Outputs:"
aws cloudformation describe-stacks \
  --region "$AWS_REGION" \
  --stack-name "$STACK_NAME" \
  --query 'Stacks[0].Outputs' \
  --output table
