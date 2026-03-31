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

read -r -p "Delete CloudFormation stack '${STACK_NAME}' in ${AWS_REGION}? Type yes: " confirm
if [[ "${confirm}" != "yes" ]]; then
  echo "Aborted."
  exit 1
fi

aws cloudformation delete-stack --stack-name "$STACK_NAME" --region "$AWS_REGION"
echo "Delete started. Wait for completion:"
echo "  aws cloudformation wait stack-delete-complete --stack-name \"$STACK_NAME\" --region \"$AWS_REGION\""
