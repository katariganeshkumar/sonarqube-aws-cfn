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

STACK_NAME="${EC2_ROLE_KMS_STACK_NAME:-ec2-role-kms-access}"
ROLE_NAME="${EC2_INSTANCE_ROLE_NAME:-test-ec2-login}"
TEMPLATE="$ROOT/SonarQube/stacks/ec2-role-kms-access.yaml"

KMS_KEY_ARN="${1:-${KMS_KEY_ARN:-}}"
if [[ -z "$KMS_KEY_ARN" ]]; then
  echo "Usage: KMS_KEY_ARN=arn:aws:kms:region:account:key/id $0" >&2
  echo "   or: $0 arn:aws:kms:region:account:key/id" >&2
  echo "Use the key ARN from the SSM Session Manager AccessDenied (kms:Decrypt) error." >&2
  exit 1
fi

echo "Deploying stack '$STACK_NAME' (role $ROLE_NAME, KMS $KMS_KEY_ARN) ..."
aws cloudformation deploy \
  --region "$AWS_REGION" \
  --stack-name "$STACK_NAME" \
  --template-file "$TEMPLATE" \
  --capabilities CAPABILITY_NAMED_IAM \
  --parameter-overrides \
    "Ec2InstanceRoleName=$ROLE_NAME" \
    "KmsKeyArn=$KMS_KEY_ARN"

echo "Done. If SSM still fails, add this role as an allowed Principal on the KMS key policy (KMS console → Key policy)."
