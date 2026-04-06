#!/usr/bin/env bash
# Grant the SonarQube EC2 instance role permission to read the RDS master secret (fixes failed user data / empty /opt/sonarqube).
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

STACK_NAME="${STACK_NAME:-dev-sonar-setup}"
ROLE_NAME="${EC2_INSTANCE_ROLE_NAME:-test-ec2-login}"

SECRET_ARN="${1:-}"
if [[ -z "$SECRET_ARN" ]]; then
  SECRET_ARN=$(aws cloudformation describe-stacks --region "$AWS_REGION" --stack-name "$STACK_NAME" \
    --query 'Stacks[0].Outputs[?OutputKey==`DbSecretArn`].OutputValue' --output text)
fi
if [[ -z "$SECRET_ARN" || "$SECRET_ARN" == "None" ]]; then
  echo "Usage: $0 [secret-arn]" >&2
  echo "Or ensure stack '$STACK_NAME' exists and exports DbSecretArn." >&2
  exit 1
fi

POLICY_DOC=$(jq -n --arg r "$SECRET_ARN" '{
  Version: "2012-10-17",
  Statement: [
    {
      Effect: "Allow",
      Action: ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"],
      Resource: $r
    }
  ]
}')

aws iam put-role-policy \
  --role-name "$ROLE_NAME" \
  --policy-name "SonarQubeReadRdsMasterSecret" \
  --policy-document "$POLICY_DOC"

echo "OK: role '$ROLE_NAME' can read $SECRET_ARN"
echo "If the secret uses a customer-managed KMS key, also run ./scripts/deploy-ec2-role-kms.sh <key-arn>"
echo "Then on the SonarQube instance (SSM): sudo cloud-init clean --logs && sudo reboot"
