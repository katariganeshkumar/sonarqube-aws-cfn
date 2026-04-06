#!/usr/bin/env bash
# Delete CloudFormation stacks created by this repo (runners first, then main, then KMS helper).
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

GITHUB_RUNNERS_STACK_NAME="${GITHUB_RUNNERS_STACK_NAME:-github-runners-dev}"
MAIN_STACK_NAME="${STACK_NAME:-dev-sonar-setup}"
KMS_HELPER_STACK_NAME="${EC2_ROLE_KMS_STACK_NAME:-ec2-role-kms-access}"

AUTO_CONFIRM=false
if [[ "${1:-}" == "--yes" ]]; then
  AUTO_CONFIRM=true
fi

stack_exists() {
  aws cloudformation describe-stacks --stack-name "$1" --region "$AWS_REGION" &>/dev/null
}

delete_one() {
  local name="$1"
  if ! stack_exists "$name"; then
    echo "Skip (not found): $name"
    return 0
  fi
  echo "Deleting stack: $name ..."
  aws cloudformation delete-stack --stack-name "$name" --region "$AWS_REGION"
  echo "Waiting for $name to finish deleting (RDS can take many minutes) ..."
  aws cloudformation wait stack-delete-complete --stack-name "$name" --region "$AWS_REGION"
  echo "Deleted: $name"
}

if [[ "$AUTO_CONFIRM" != true ]]; then
  echo "This will delete these stacks in ${AWS_REGION} if they exist:"
  echo "  1) ${GITHUB_RUNNERS_STACK_NAME}"
  echo "  2) ${MAIN_STACK_NAME}"
  echo "  3) ${KMS_HELPER_STACK_NAME}"
  read -r -p "Type yes to continue: " confirm
  if [[ "${confirm}" != "yes" ]]; then
    echo "Aborted."
    exit 1
  fi
fi

delete_one "$GITHUB_RUNNERS_STACK_NAME"
delete_one "$MAIN_STACK_NAME"
delete_one "$KMS_HELPER_STACK_NAME"

echo "All listed stacks are gone (or were already absent)."
