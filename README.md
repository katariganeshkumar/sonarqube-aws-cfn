# SonarQube on AWS (nested CloudFormation)

This repository defines a **SonarQube** deployment on **EC2 (Ubuntu 22.04)** with **Amazon RDS for PostgreSQL**, an **Application Load Balancer**, and optional **GitHub Actions** integration. The VPC is **not** created here—you supply an existing VPC and subnets.

## Architecture

| Piece | Template | Role |
|--------|-----------|------|
| **RDS** | `SonarQube/templates/rds.yaml` | PostgreSQL, Secrets Manager master secret, DB subnet group |
| **SonarQube (ALB)** | `SonarQube/templates/sonarqube.yaml` | Internet-facing ALB, target group (port 9000), HTTP listener on 80 |
| **EC2** | `SonarQube/templates/ec2.yaml` | Ubuntu instance, Docker, SonarQube container, registers instance with the target group |
| **Root stack** | `SonarQube/stacks/dev-sonar-setup.yaml` | Security groups (ALB / EC2 / RDS) and three nested stacks |

The SonarQube **compute OS is Ubuntu Server 22.04 LTS (Jammy)** (x86_64, HVM, EBS gp3). The default AMI comes from the public SSM parameter **`/aws/service/canonical/ubuntu/server/jammy/stable/current/amd64/hvm/ebs-gp3/ami-id`**. User data installs `docker.io`, `jq`, and `awscli`, then runs the official `sonarqube:lts-community` image against RDS.

## Prerequisites

- An **existing VPC** with:
  - At least **two** private subnets in **different AZs** for RDS and (typically) for the app instance.
  - **Public** (or ALB-facing) subnets in **two+ AZs** for the load balancer.
  - If the SonarQube instance has **no public IP**, a **NAT gateway** (or equivalent) so the instance can pull Docker images, reach Secrets Manager, and reach RDS endpoints.
- **AWS CLI** configured for your account and region.
- An **S3 bucket** for `aws cloudformation package` (nested stacks must be uploaded to S3).
- **`jq`** on your machine if you use helper scripts that process JSON (optional for raw CLI usage).

## Configure parameters

1. Copy **`.env.example`** to **`.env`** and set at least `AWS_REGION` and `STACK_NAME` (for example `dev-sonar-setup`).
2. Edit **`parameters/dev.json`** (or **`parameters/prod.json`**) and replace placeholder subnet and VPC IDs with values from **your** VPC.

Optional: set **`SshIngressCidr`** to your IP range if you want SSH to the instance; leave **`""`** to disable the rule.

To override the Ubuntu AMI, add **`LatestAmiId`** to your parameters file with another **SSM parameter path** or a specific AMI ID (must match the parameter type your template expects—SSM resolution is used by default in the templates).

## Deploy (package + deploy)

Nested stacks require **`aws cloudformation package`** so child templates are uploaded to S3.

**Script (recommended):** set **`CFN_TEMPLATE_BUCKET`**, **`AWS_REGION`**, **`STACK_NAME`**, and **`ENV_FILE_PARAMETERS`** in **`.env`**, then run:

```bash
./scripts/deploy.sh
```

**Manual equivalent:**

```bash
export AWS_REGION=us-east-1
export CFN_TEMPLATE_BUCKET=your-cfn-artifacts-bucket

aws cloudformation package \
  --template-file SonarQube/stacks/dev-sonar-setup.yaml \
  --s3-bucket "$CFN_TEMPLATE_BUCKET" \
  --output-template-file SonarQube/stacks/packaged-dev-sonar-setup.yaml

aws cloudformation deploy \
  --region "$AWS_REGION" \
  --stack-name dev-sonar-setup \
  --template-file SonarQube/stacks/packaged-dev-sonar-setup.yaml \
  --capabilities CAPABILITY_IAM \
  --parameter-overrides file://parameters/dev.json
```

After the stack completes, open **`SonarQubeUrl`** from the stack outputs (HTTP on the ALB). Complete the SonarQube first-time admin setup and change the default password.

## Delete the stack

```bash
./scripts/delete-stack.sh
```

Confirm by typing **`yes`**. Wait for completion if needed:

```bash
aws cloudformation wait stack-delete-complete --stack-name "$STACK_NAME" --region "$AWS_REGION"
```

## GitHub Actions and Sonar scanner

- Copy **`examples/github-actions/sonarqube.yml`** to **`.github/workflows/sonarqube.yml`** (sample is outside `.github/` so pushes work without the GitHub **`workflow`** OAuth scope; after copying, enable Actions in the repo UI).
- Add repository secrets: **`SONAR_TOKEN`**, **`SONAR_HOST_URL`** (use your **`SonarQubeUrl`** output, e.g. `http://your-alb-dns`, unless you terminate TLS elsewhere).
- To push workflow files with the GitHub CLI, refresh scopes: **`gh auth refresh -s workflow`**.
- **`SonarQube/templates/github-oidc.yaml`** is an optional template for **OIDC**-based AWS access from GitHub Actions (narrow the IAM policy before production).

## GitHub OIDC (optional)

Deploy **`SonarQube/templates/github-oidc.yaml`** as its own stack (parameters: org, repo, environment, optional existing OIDC provider ARN). Use the output role ARN as **`AWS_ROLE_ARN`** in Actions if you automate **`package` / `deploy`**.

## Troubleshooting

| Symptom | Things to check |
|--------|-------------------|
| Instance does not pull Docker image | Private subnet route to **NAT**; security group egress; instance role allows **Secrets Manager** read. |
| SonarQube never becomes healthy on the ALB | Container listening on **9000**; target group port **9000**; EC2 security group allows **9000 from the ALB security group**. |
| RDS connection errors from user data | RDS security group allows **5432 from the EC2 security group**; wait loop may need more time on first boot (large AMI / slow RDS). |
| `package` fails | **S3 bucket** in the same region; IAM permissions for `s3:PutObject` on the prefix used by `package`. |
| Ubuntu SSM AMI not found | Set **`LatestAmiId`** to another Canonical path (see [Ubuntu on AWS – find images](https://documentation.ubuntu.com/aws/en/latest/aws-how-to/instances/find-ubuntu-images/)) or a specific **Jammy 22.04** AMI ID for your region. |

## Layout

```
SonarQube/
  stacks/
    dev-sonar-setup.yaml      # Root nested stack
  templates/
    rds.yaml                  # PostgreSQL + secret
    ec2.yaml                  # Ubuntu + Docker + SonarQube + target attachment
    sonarqube.yaml            # ALB + target group + listener
    github-oidc.yaml          # Optional CI IAM role
examples/
  github-actions/
    sonarqube.yml             # Copy to .github/workflows/ to enable CI scan
parameters/
  dev.json
  prod.json
scripts/
  deploy.sh
  delete-stack.sh
```

## License

Use and modify according to your organization’s policies. SonarQube and Ubuntu trademarks belong to their respective owners.
