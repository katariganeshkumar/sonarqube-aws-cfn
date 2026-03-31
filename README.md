# SonarQube on AWS (nested CloudFormation)

This repository defines a **dev-only** **SonarQube** deployment on **EC2 (Ubuntu 22.04)** with **Amazon RDS for PostgreSQL**. By default (**`EnableCloudFront`** = **`true`**) it also creates an **internal Application Load Balancer** and a **CloudFront** distribution using a **VPC origin**, so you get a public **HTTPS** URL on **`https://<id>.cloudfront.net`**. You can still use **`http://<private-ip>:9000`** from the VPC (**`SonarQubeIngressCidr`**). An optional **EC2 Instance Connect Endpoint** supports **SSH** without a bastion. Optional **GitHub Actions** self-hosted runners are supported.

## Architecture

| Piece | Template | Role |
|--------|-----------|------|
| **RDS** | `SonarQube/templates/rds.yaml` | PostgreSQL, Secrets Manager master secret, DB subnet group |
| **EC2 (SonarQube)** | `SonarQube/templates/ec2.yaml` | **t3.medium**, **50 GiB gp3** root, Ubuntu, Docker, SonarQube on **port 9000** |
| **ALB + CloudFront** | `SonarQube/templates/alb-cloudfront.yaml` | Internal ALB :80 to EC2:9000; CloudFront VPC origin; **HTTPS** viewers |
| **EC2 (GitHub runners)** | `SonarQube/templates/github-runner-ec2.yaml` | Optional Auto Scaling Group (**20 GiB gp3**), GitHub Actions runner |
| **Root stack** | `SonarQube/stacks/dev-sonar-setup.yaml` | Security groups, optional **Instance Connect Endpoint**, nested stacks |

The SonarQube **compute OS is Ubuntu Server 22.04 LTS (Jammy)**. User data installs `docker.io`, `jq`, and `awscli`, then runs **`sonarqube:lts-community`** against RDS.

### How to connect

| Path | Use case |
|------|-----------|
| **CloudFront** | Browser or CI from the public internet: stack outputs **`CloudFrontUrl`** / **`CloudFrontDomainName`** (**HTTPS**). |
| **VPC** | From another instance, VPN, or TGW: **`SonarQubeUrl`** (`http://<private-ip>:9000`). |
| **SSM port forwarding** | From your laptop (no VPN): `aws ssm start-session --target <Ec2InstanceId> --document-name AWS-StartPortForwardingSession --parameters '{"portNumber":["9000"],"localPortNumber":["9000"]}'` then **`http://localhost:9000`**. |
| **EC2 Instance Connect Endpoint** | When **`EnableInstanceConnectEndpoint`** is **`true`**, use the console **Connect** flow or **`aws ec2-instance-connect open-tunnel`** for **SSH** (SonarQube UI remains on **9000**). |

Set **`SonarQubeIngressCidr`** (and **`InstanceConnectClientCidr`**) to your **VPC CIDR** (e.g. **`10.5.0.0/22`**) or a tighter range.

After first login, set **Administration - General - Server base URL** in SonarQube to your **`CloudFrontUrl`** so redirects and links match the hostname clients use.

### Optional self-hosted GitHub Actions runners

When **`EnableGitHubRunners`** is **`true`**, the stack deploys **`github-runner-ec2.yaml`**. Supply a registration token (**`env/github-runner.env`**) as before.

## Prerequisites

- **VPC** with at least **two** private subnets in **different AZs** (RDS subnet group and internal ALB).
- **NAT** (or egress path) if SonarQube EC2 is private and must pull Docker images and call Secrets Manager.
- **AWS CLI** and an **S3 bucket** for **`aws cloudformation package`**.

## Configure parameters

1. Copy **`.env.example`** to **`.env`** (`AWS_REGION`, `STACK_NAME`, `CFN_TEMPLATE_BUCKET`).
2. Edit **`parameters/dev.json`**. Key parameters:
   - **`EnableCloudFront`** — **`true`** (default) for **`CloudFrontUrl`**; **`false`** to skip ALB/CloudFront.
   - **`CloudFrontVpcOriginPrefixListId`** — managed prefix list **`com.amazonaws.global.cloudfront.origin-facing`** in your region (default **`pl-3b927c52`** is correct for **us-east-1**; override elsewhere).
   - **`SonarQubeIngressCidr`** — who may call SonarQube on **9000** (often VPC CIDR).
   - **`EnableInstanceConnectEndpoint`** — **`true`** / **`false`**.
   - **`InstanceConnectClientCidr`** — who may use the endpoint on **443** (often same as VPC CIDR).

Discover VPC/subnets:

```bash
export AWS_REGION=us-east-1
aws ec2 describe-vpcs --region "$AWS_REGION" \
  --query 'Vpcs[*].{VpcId:VpcId,Name:Tags[?Key==`Name`]|[0].Value,Cidr:CidrBlock}' --output table
aws ec2 describe-subnets --region "$AWS_REGION" \
  --filters "Name=vpc-id,Values=vpc-0319bb1c6528dd476" \
  --query 'Subnets[*].{SubnetId:SubnetId,AZ:AvailabilityZone,Name:Tags[?Key==`Name`]|[0].Value}' --output table
```

Resolve the CloudFront prefix list ID if not in **us-east-1**:

```bash
aws ec2 describe-managed-prefix-lists --region "$AWS_REGION" \
  --filters "Name=prefix-list-name,Values=com.amazonaws.global.cloudfront.origin-facing" \
  --query 'PrefixLists[0].PrefixListId' --output text
```

Optional **`SshIngressCidr`** for direct SSH to the SonarQube instance (in addition to Instance Connect when enabled).

## Deploy (package + deploy)

```bash
./scripts/deploy.sh
```

**Manual:** `aws cloudformation package` on **`SonarQube/stacks/dev-sonar-setup.yaml`**, then **`deploy`** with **`file://parameters/dev.json`**.

After deploy, use outputs **`CloudFrontUrl`** (when CloudFront is enabled), **`SonarQubeUrl`**, **`SonarQubePrivateIp`**, **`Ec2InstanceId`**, and optionally **`InstanceConnectEndpointId`**.

## Delete the stack

```bash
./scripts/delete-stack.sh
```

## GitHub Actions and Sonar scanner

- **`SONAR_HOST_URL`** must be reachable from the runner. With **`EnableCloudFront`** **`true`**, use **`CloudFrontUrl`** for **`ubuntu-latest`** or any public runner. For runners **in the same VPC**, **`SonarQubeUrl`** is enough.
- Copy **`examples/github-actions/sonarqube.yml`** to **`.github/workflows/`** when ready.

## GitHub OIDC (optional)

Deploy **`SonarQube/templates/github-oidc.yaml`** as a separate stack for CI IAM.

## Troubleshooting

| Symptom | Things to check |
|--------|-------------------|
| CloudFront 502/503 | SonarQube still starting; ALB target health; EC2 allows **9000** from **`AlbSecurityGroup`**; prefix list ID matches **region**. |
| Cannot open SonarQube on private IP | Client IP must fall under **`SonarQubeIngressCidr`**. |
| Docker pull fails | **NAT** / egress for private subnets; **security group egress** all. |
| RDS connection errors | RDS SG allows **5432** from the SonarQube EC2 SG. |
| Instance Connect / SSH fails | **`InstanceConnectClientCidr`** includes your source; EC2 SG allows **22** from the endpoint SG (when EIC is enabled). |
| `package` fails | **S3 bucket** in region; **`s3:PutObject`** on the prefix. |

## Layout

```
SonarQube/
  stacks/
    dev-sonar-setup.yaml
  templates/
    rds.yaml
    ec2.yaml
    alb-cloudfront.yaml
    github-runner-ec2.yaml
    github-oidc.yaml
examples/github-actions/sonarqube.yml
env/github-runner.env.example
parameters/dev.json
scripts/deploy.sh
scripts/delete-stack.sh
```

## License

Add your license terms here if you publish this repository.
