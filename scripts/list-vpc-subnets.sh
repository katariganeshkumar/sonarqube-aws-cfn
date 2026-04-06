#!/usr/bin/env bash
# List subnets in a VPC (Name tag, ID, AZ). Use output to fill parameters/dev.json and RunnerSubnetId in parameters/github-runners.json.
set -euo pipefail
: "${1:?Usage: $0 <vpc-id>   (optional: set AWS_REGION in .env)}"
VPC_ID="$1"
REGION="${AWS_REGION:-us-east-1}"
aws ec2 describe-subnets --region "$REGION" --filters "Name=vpc-id,Values=$VPC_ID" \
  --query 'Subnets | sort_by(@, &AvailabilityZone) | [].[SubnetId,AvailabilityZone,Tags[?Key==`Name`].Value | [0]]' \
  --output table
