# SonarQube on AWS (nested CloudFormation)

This repository defines a **dev-only** **SonarQube** deployment on **EC2 (Ubuntu 22.04)** with **Amazon RDS for PostgreSQL**. By default (**`EnableCloudFront`** = **`true`**) it also creates an **internal Application Load Balancer** and a **CloudFront** distribution using a **VPC origin**, so you get a public **HTTPS** URL on **`https://<id>.cloudfront.net`**. You can still use **`http://<private-ip>:9000`** from the VPC (**`SonarQubeIngressCidr`**). An optional **EC2 Instance Connect Endpoint** supports **SSH** without a bastion. Optional **GitHub Actions** self-hosted runners are supported.

## Architecture

| Piece | Template | Role |
|--------|-----------|------|
| **RDS** | `SonarQube/templates/rds.yaml` | PostgreSQL, Secrets Manager master secret, DB subnet group |
| **EC2 (SonarQube)** | `SonarQube/templates/ec2.yaml` | **t3.medium**, **50 GiB gp3**; uses existing instance profile (**`test-ec2-login`** by default), no IAM in template |
| **ALB + CloudFront** | `SonarQube/templates/alb-cloudfront.yaml` | Internal ALB :80 to EC2:9000; CloudFront VPC origin; **HTTPS** viewers |
| **EC2 (GitHub runner)** | `SonarQube/templates/github-runner-ec2.yaml` | **t3.medium** by default (**20 GiB gp3**), **Name** **`github-runner`**; Actions runner tarball in **`~/actions-runner`** (you run **`config.sh`** yourself) |
| **Root stack** | `SonarQube/stacks/dev-sonar-setup.yaml` | Security groups, optional **Instance Connect Endpoint**, nested stacks |
| **IAM (optional)** | `SonarQube/templates/iam-sonarqube-ec2.yaml` | Deploy separately for a **named** SonarQube EC2 role + instance profile |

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

### GitHub runner EC2 (separate stack)

The optional runner is **one EC2** (default **Name** **`github-runner`**) with the **actions/runner** tarball unpacked under **`/home/ubuntu/actions-runner`**. CloudFormation does **not** register the runner with GitHub; connect with **SSM** or **SSH** and run **`./config.sh`** (and **`./svc.sh`**) when you are ready.

1. Edit **`parameters/github-runners.json`**: **`VpcId`** and **`RunnerSubnetId`** must be the **same VPC** as SonarQube (match **`VpcId`** and the **first** **`AppSubnetIds`** entry in **`parameters/dev.json`**). Wrong IDs fail validation with *parameter value … does not exist*. **`LatestAmiId`**, optional **`RunnerKmsKeyArn`** (**`""`** if no CMK).
2. Run **`./scripts/deploy-github-runners.sh`** (needs **`.env`**: **`AWS_REGION`**, **`CFN_TEMPLATE_BUCKET`**).

Default stack name: **`github-runners-dev`**. Optional env overrides: **`env/github-runner.env.example`**.

**Same stack as SonarQube:** set **`EnableGitHubRunners`** to **`true`** in **`parameters/dev.json`**; the runner uses the **first** subnet in **`RunnerSubnetIds`**.

## Prerequisites

- **VPC** with at least **two** private subnets in **different AZs** (RDS subnet group and internal ALB).
- **NAT** (or egress path) if SonarQube EC2 is private and must pull Docker images and call Secrets Manager.
- **AWS CLI** and an **S3 bucket** for **`aws cloudformation package`**.

## IAM for the SonarQube EC2 instance

This stack **does not create** an IAM role for SonarQube. The EC2 instance uses an **existing** IAM **instance profile** whose name you set with **`SonarQubeEc2InstanceProfileName`** (default **`test-ec2-login`**).

That role (behind the profile) must allow:

- **SSM** (for example **`AmazonSSMManagedInstanceCore`**) so you can use Session Manager.
- **`secretsmanager:GetSecretValue`** on the **RDS master secret** this stack creates (see output **`DbSecretArn`**) so user data can read DB credentials.
- If your org uses a **customer managed KMS key** for Session Manager or for the Secrets Manager secret, the role also needs **`kms:Decrypt`** (and usually **`kms:GenerateDataKey`**, **`kms:DescribeKey`**) on that key. Without it, SSM shows *AccessDeniedException* on **`kms:Decrypt`** during the session handshake.

Attach KMS access with CloudFormation (one-time per role/key):

```bash
./scripts/deploy-ec2-role-kms.sh 'arn:aws:kms:REGION:ACCOUNT:key/KEY-ID'
# or: KMS_KEY_ARN=arn:aws:kms:... ./scripts/deploy-ec2-role-kms.sh
```

Template: **`SonarQube/stacks/ec2-role-kms-access.yaml`**. If sessions still fail, add **`arn:aws:iam::ACCOUNT:role/test-ec2-login`** (or your role name) as an allowed **Principal** on the **KMS key policy** in the KMS console.

Override the profile name in **`parameters/dev.json`** if your profile is named differently.

The optional template **`SonarQube/templates/iam-sonarqube-ec2.yaml`** is only if you want CloudFormation to create a dedicated SonarQube role/profile in another stack; it is **not** wired into the main stack by default.

## Configure parameters

1. Copy **`.env.example`** to **`.env`** (`AWS_REGION`, `STACK_NAME`, `CFN_TEMPLATE_BUCKET`).
2. Edit **`parameters/dev.json`**. Key parameters:
   - **`EnableCloudFront`** — **`true`** (default) for **`CloudFrontUrl`**; **`false`** to skip ALB/CloudFront.
   - **`CloudFrontVpcOriginPrefixListId`** — managed prefix list **`com.amazonaws.global.cloudfront.origin-facing`** in your region (default **`pl-3b927c52`** is correct for **us-east-1**; override elsewhere).
   - **`SonarQubeIngressCidr`** — who may call SonarQube on **9000** (often VPC CIDR).
   - **`EnableInstanceConnectEndpoint`** — **`true`** / **`false`**.
   - **`InstanceConnectClientCidr`** — who may use the endpoint on **443** (often same as VPC CIDR).
   - **`SonarQubeEc2InstanceProfileName`** — existing IAM instance profile for SonarQube EC2 (default **`test-ec2-login`**).
   - **`DatabaseSubnetIds`** — DB subnets first (e.g. **`340b-cicd-subnet-db-b-us-east-1`** → **`subnet-0481b921cc6a32ccd`**), then a second AZ (required by RDS).
   - **`AppSubnetIds`** / **`RunnerSubnetIds`** — tools subnet first, then the other AZ for the internal ALB. SonarQube EC2 and the Instance Connect Endpoint use the **first** subnet in **`AppSubnetIds`**. When **`EnableGitHubRunners`** is **`true`**, the runner EC2 uses the **first** subnet in **`RunnerSubnetIds`**. The standalone **`github-runners.json`** file uses a single **`RunnerSubnetId`**. Run **`./scripts/list-vpc-subnets.sh <vpc-id>`** if IDs differ in your account.

**Subnet layout (340b-cicd-style):** RDS subnet group and internal ALB each need subnets in **two AZs**. **`DatabaseSubnetIds`** should lead with **db-b**, then the other AZ; **`AppSubnetIds`** / **`RunnerSubnetIds`** should lead with **tools-a**, then the other AZ. **Subnet IDs are per VPC** — copy them from the SonarQube EC2 details pane or run **`./scripts/list-vpc-subnets.sh <vpc-id>`** (e.g. **`vpc-0310ae16622ddb42b`** if that is your live VPC).

| Name (tag) | Example ID (replace from your VPC) | AZ | Use |
|------------|-------------------------------------|-----|-----|
| `340b-cicd-subnet-db-b-us-east-1` | *(from `list-vpc-subnets.sh`)* | us-east-1b | RDS (**first** in **`DatabaseSubnetIds`**) |
| `340b-cicd-subnet-tools-a-us-east-1` | `subnet-03a70b5ee9312b3d` | us-east-1a | SonarQube EC2, EIC, runners (**first** in app/runner lists) — only valid for the VPC where that subnet exists |

Discover VPC/subnets:

```bash
export AWS_REGION=us-east-1
aws ec2 describe-vpcs --region "$AWS_REGION" \
  --query 'Vpcs[*].{VpcId:VpcId,Name:Tags[?Key==`Name`]|[0].Value,Cidr:CidrBlock}' --output table
./scripts/list-vpc-subnets.sh vpc-YOUR_VPC_ID
```

Resolve the CloudFront prefix list ID if not in **us-east-1**:

```bash
aws ec2 describe-managed-prefix-lists --region "$AWS_REGION" \
  --filters "Name=prefix-list-name,Values=com.amazonaws.global.cloudfront.origin-facing" \
  --query 'PrefixLists[0].PrefixListId' --output text
```

Optional **`SshIngressCidr`** for direct SSH to the SonarQube instance (in addition to Instance Connect when enabled).

## Deploy (package + deploy)

**`scripts/deploy.sh`** needs **Python 3** on your PATH: it turns **`parameters/dev.json`** into **`Key=Value`** overrides for the main stack (AWS CLI does not allow mixing **`file://`** with extra overrides).

After the main stack finishes, it runs **`scripts/deploy-github-runners.sh`** (unless **`SKIP_GITHUB_RUNNERS_DEPLOY=true`** is set), which deploys **`github-runners-dev`** from **`parameters/github-runners.json`** (no GitHub token required).

```bash
./scripts/deploy.sh
```

**Manual:** `aws cloudformation package` on **`SonarQube/stacks/dev-sonar-setup.yaml`**, then **`deploy`** with **`--parameter-overrides`** as **`Key=Value`** pairs (or a single **`file://`** argument only if you are not adding overrides from the environment).

After deploy, use outputs **`CloudFrontUrl`** (when CloudFront is enabled), **`SonarQubeUrl`**, **`SonarQubePrivateIp`**, **`Ec2InstanceId`**, and optionally **`InstanceConnectEndpointId`**.

## Delete the stack

```bash
./scripts/delete-stack.sh
```

To remove **everything** this repo typically creates (GitHub runners stack, then main **`STACK_NAME`**, then optional **`ec2-role-kms-access`** if present):

```bash
./scripts/delete-all-stacks.sh
# non-interactive: ./scripts/delete-all-stacks.sh --yes
```

If you only use **`delete-stack.sh`**, delete **`github-runners-dev`** yourself first if it exists:

```bash
aws cloudformation delete-stack --stack-name github-runners-dev --region "$AWS_REGION"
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
| SSM Session Manager: **`kms:Decrypt` AccessDenied** on instance role | Org CMK for SSM/Secrets: run **`./scripts/deploy-ec2-role-kms.sh`** with that key ARN; update **KMS key policy** to allow the EC2 role. |
| No **github-runner** EC2 | Run **`./scripts/deploy-github-runners.sh`**. **`VpcId`** / **`RunnerSubnetId`** must match **`parameters/dev.json`** (same VPC as SonarQube; **`RunnerSubnetId`** = first **`AppSubnetIds`** is a safe default). |
| **`github-runners-dev`** *ROLLBACK_COMPLETE* | CloudFormation cannot update that state. **`aws cloudformation delete-stack --stack-name github-runners-dev --region $AWS_REGION`**, wait for delete, fix **`parameters/github-runners.json`**, deploy again. |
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
    iam-sonarqube-ec2.yaml
    github-runner-ec2.yaml
    github-oidc.yaml
examples/github-actions/sonarqube.yml
env/github-runner.env.example
parameters/dev.json
parameters/github-runners.json
scripts/deploy.sh
scripts/deploy-github-runners.sh
scripts/list-vpc-subnets.sh
scripts/delete-stack.sh
scripts/delete-all-stacks.sh
SonarQube/stacks/github-runners-only.yaml
SonarQube/stacks/ec2-role-kms-access.yaml
scripts/deploy-ec2-role-kms.sh
```

## License

Add your license terms here if you publish this repository.




to delete all - ./scripts/delete-all-stacks.sh --yes