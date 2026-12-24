# Golang AWS ECS App

Template for a Golang application running on AWS ECS. The app mode is selected by **trigger_type**: scheduled runs via EventBridge, an always-on API behind a public Application Load Balancer, or an internal API behind an internal ALB for service-to-service calls inside your VPC.

For a **detailed workflow and concept guide** (ECS, tasks, task definition, IAM, deployment and runtime flows with diagrams), see **[ARCHITECTURE.md](ARCHITECTURE.md)**.

# Technology Stack

- Golang 1.27.5
- Docker
- Terraform (single main stack; state in S3)
- Tags + AWS Resource Groups for cost/resource grouping
- GitHub Actions

# Architecture

## Overview

- **ECS Fargate** (or FARGATE_SPOT / EC2): tasks run in a single ECS cluster. Image is built and pushed to **ECR**; Terraform manages the task definition, cluster, and trigger-specific resources.
- **Shared resources** (always created): ECS cluster, ECR repository, task definition, task IAM roles, CloudWatch log group, Resource Groups (`rg-{repo}-{env}` and optionally `rg-project-{project}-{env}`).
- **Tags on all resources:** `Environment`, `Repository`, `Project` (for Cost Explorer and Resource Groups).
- **Trigger-specific resources** are created only when the matching `trigger_type` is set; the other trigger's resources are not created. No Terraform files are commented out—selection is done via the `trigger_type` variable.

## Trigger: EventBridge (scheduled) — `trigger_type = "ecs_eventbridge"`

- **Use case:** Batch or cron-style workloads that run on a schedule.
- **Resources:** CloudWatch Events rule (schedule), EventBridge target (run ECS task), SQS DLQ for failed invocations, IAM role for Events to run tasks.
- **Behaviour:** The rule triggers the ECS cluster to run the task definition; no long-lived ECS service. Schedule can be enabled/disabled per environment (e.g. disabled in staging, enabled in prod).

## Trigger: API service (ALB) — `trigger_type = "ecs_api_service"`

- **Use case:** HTTP API or web service that must be always available.
- **Resources:** ECS service (desired count ≥ 1), Application Load Balancer, target group, security groups (ECS + ALB), optional auto-scaling. Optionally: ACM certificate, Route53 record, HTTPS listener when `API_DOMAIN` / `API_ROOT_DOMAIN` are set.
- **Behaviour:** ALB forwards traffic to the ECS service; tasks listen on port 8080 (e.g. `/healthcheck` for ALB health checks).

## Trigger: Internal API service (internal ALB) — `trigger_type = "ecs_internal_api_service"`

- **Use case:** Internal/service-to-service HTTP API called by other workloads (ECS, EC2, VPC-attached Lambda) inside the VPC; not reachable from the internet.
- **Resources:** Same as the API service, but the ALB is **internal** and placed in private subnets (no auto-assign public IP; falls back to all VPC subnets on the default VPC), ALB ingress is restricted to the VPC CIDR, and the app port (8080) only accepts traffic from the ALB security group.
- **Behaviour:** Callers inside the VPC use the ALB DNS name (Terraform output `api_base_url`) or the optional custom domain (`API_DOMAIN`; the Route53 record resolves to private IPs). For production use set `VPC_NAME` to a VPC with private subnets (no auto-assign public IP) and a NAT path so tasks can pull images without public IPs.

# Trigger type mechanism

- **Variable:** `trigger_type` is set in `config.global` or overridden in `config.<env>` (e.g. `config.staging`, `config.prod`). Valid values:
  - `ecs_eventbridge` — EventBridge schedule (default).
  - `ecs_api_service` — public ALB + ECS service.
  - `ecs_internal_api_service` — internal ALB + ECS service (VPC-only).
  - `ecs_background_service` — ECS service with no ALB (long-running worker; `MIN_COUNT` tasks).
- **Terraform:** `terraform/main/ecs_eventbridge.tf` and `terraform/main/ecs_api_service.tf` both remain in the repo. Each resource uses `count` or a local (e.g. `local.ecs_eventbridge_enabled`, `local.ecs_api_service_enabled`) so that only the chosen trigger's resources are created.
- **Switching triggers:** Change `trigger_type` in config and re-deploy. If Terraform reports a cycle (e.g. when moving between trigger types), the apply script runs a **two-phase apply**: it temporarily sets `trigger_type = "none"` (creating neither trigger), applies, then restores your chosen value and applies again. No manual state edits or file uncommenting.
- **API service options:** When using `ecs_api_service` or `ecs_internal_api_service`, set `API_DOMAIN` and `API_ROOT_DOMAIN` in `config.<env>` if you want a custom domain and HTTPS; otherwise the ALB is available by its DNS name on HTTP only (for the internal trigger, only from inside the VPC).

# Setting Up Your Development Environment

## Clone and Clean the template (if using GitHub)

- Navigate to the template repo (e.g. NRD-Tech/nrdtech-golang-aws-ecs or your fork).
- Log into your GitHub account (otherwise the "Use this template" option will not show up).
- Click "Use this template" → Create a new repository.
- Clone your newly created repository.
- If you want to change the license to be proprietary: [Go to Proprietary Licensing Section](#how-to-use-this-template-for-a-proprietary-project).

## Clone and Clean the template (if NOT using GitHub)

```
git clone <template-repo-url> my-project
cd my-project
rm -fR .git .idea
git init
git add .
git commit -m 'init'
```

- If you want to change the license to be proprietary follow these instructions: [Go to Proprietary Licensing Section](#how-to-use-this-template-for-a-proprietary-project)

# Configuring the App for AWS Deployment

## OIDC Pre-Requisite

- You must have previously set up the AWS Role for OIDC and S3 bucket for the Terraform state files
- The easiest way to do this is to use the NRD-Tech Terraform Bootstrap template
  - [https://github.com/NRD-Tech/nrdtech-terraform-aws-account-bootstrap](https://github.com/NRD-Tech/nrdtech-terraform-aws-account-bootstrap)
  - After following the README.md instructions in the bootstrap template project you should have:
    - An AWS Role ARN
    - An AWS S3 bucket for the Terraform state files

## AWS Pre-Requisite

- Configure VPC Subnets with names that have "private" or "public" in them
  - Examples:
    - public-subnet-west-2a
    - private-subnet-west-2a
  - Terraform uses this to determine in which subnets to deploy the tasks

## Configure Settings

- Edit config.global
  - At a minimum set:
    - APP_IDENT_WITHOUT_ENV
    - TERRAFORM_STATE_BUCKET
    - AWS_DEFAULT_REGION
    - AWS_ROLE_ARN
    - LAUNCH_TYPE — one of EC2, FARGATE, or FARGATE_SPOT (EC2 requires an ECS cluster with an EC2 capacity provider)
    - **trigger_type** — `ecs_eventbridge` (scheduled), `ecs_api_service` (public ALB + service), or `ecs_internal_api_service` (internal ALB + service). See [Architecture](#architecture) and [Trigger type mechanism](#trigger-type-mechanism).
  - Optional: set `VPC_NAME` to a VPC tag name for a custom VPC; leave unset for the default VPC.
- Edit go.mod — set the module name (e.g. same as APP_IDENT_WITHOUT_ENV).
- For **ecs_eventbridge**: ensure your app and Dockerfile support a short-lived task (run and exit). For **ecs_api_service** / **ecs_internal_api_service**: ensure the app exposes HTTP on port 8080 (e.g. `/healthcheck` for the ALB). `setup.py` writes a Fiber v3 starter for the API types.

* Commit your changes to git

```
git add .
git commit -a -m 'updated config'
```

## Enable GitHub Flow Deployment (Default and Preferred Method)

`setup.py --enable-github-workflow` turns the workflow on (or rename `.github/workflows/github_flow.yml.disabled` to `github_flow.yml`). It reads the role and region from `config.global`.

| Event | What runs |
|-------|-----------|
| Pull request to `main` | Tests, Terraform scan, and a staging plan posted as a PR comment |
| Push to `main` | Tests, Terraform scan, and a staging plan |
| Publish a GitHub release (`./create-release.sh`) | Tests and a production plan |
| Actions → Run workflow | Deploys or destroys the environment you pick |
| Push a tag `destroy-staging-*` / `destroy-prod-*` | Destroys that environment |
| Every Monday | Drift check on staging and production |

`GITHUB_APPROVAL_MODE` in `config.global` decides how plans get applied:

- `dispatch` (default): a push or release only plans. To apply, use **Actions → Run workflow**. Production only runs from `main` or a `v*` tag.
- `environment`: a push or release also applies, after approval on the `staging` / `production` GitHub Environment. **Add required reviewers to both environments first.** Without them GitHub does not pause, and the apply runs straight away.

Destroy tags also go through those environments, so without required reviewers anyone who can push a tag can destroy production.

### Testing the API after deploy (trigger_type = ecs_api_service)

1. **Get the API URL**
   - If you set **API_DOMAIN** in config (e.g. `api-staging.mycompany.com`): use `https://<API_DOMAIN>`.
   - Otherwise, from the project root (with env and AWS set up), run:
     ```bash
     cd terraform/main && terraform output -raw api_base_url
     ```
   - Or in AWS Console: EC2 → Load Balancers → select the `*-alb` → copy DNS name; use `http://<dns-name>`.

2. **Check health (ALB relies on this)**
   ```bash
   curl -s -o /dev/null -w "%{http_code}" https://api-staging.mycompany.com/healthcheck
   ```
   Expect `200`. The ALB health check is configured for `GET /healthcheck` → 200; your app must expose that route.

3. **Hit other routes**
   ```bash
   curl https://api-staging.mycompany.com/
   curl https://api-staging.mycompany.com/ping
   ```
   Replace the host with your API_DOMAIN or ALB DNS. `GET /healthcheck` must return 200 or the ALB marks the targets unhealthy.

### Testing EventBridge deploy (trigger_type = ecs_eventbridge)

Run one task manually in the ECS cluster (AWS Console: ECS → Clusters → your cluster → Run new task, or use `aws ecs run-task`), then check CloudWatch Logs for the log group `/ecs/<APP_IDENT>` to confirm the container ran.

## Un-Deploying

### Un-Deploying with GitHub Flow

- **Via tags:** Push a destroy tag to run the destroy job in the workflow.
  - Staging: `git tag destroy-staging-1 && git push origin destroy-staging-1`
  - Production: `git tag destroy-prod-1 && git push origin destroy-prod-1`
- **Manually:** Run the destroy script locally (with AWS credentials and env loaded):
  - Staging: `ENVIRONMENT=staging ./deploy.sh -d`
  - Production: `ENVIRONMENT=prod ./deploy.sh -d`

# Misc How-To's

## How to use this template for a proprietary project

This project's license (MIT License) allows for you to create proprietary code based on this template.

Here are the steps to correctly do this:

1. Replace the LICENSE file with your proprietary license terms if you wish to use your own license.
2. Optionally, include a NOTICE file stating that the original work is licensed under the MIT License and specify the parts of the project that are governed by your proprietary license.

## How to run the Docker image locally

```
aws ecr get-login-password --region <AWS_REGION> | \
  docker login --username AWS --password-stdin <ACCOUNT>.dkr.ecr.<REGION>.amazonaws.com

docker run --rm -p 8080:8080 <ACCOUNT>.dkr.ecr.<REGION>.amazonaws.com/<APP_IDENT>_repository:latest
```

Then open `http://localhost:8080` (and e.g. `http://localhost:8080/healthcheck` for the API service trigger).

## How to inspect the Docker image

```
alias dive="docker run -ti --rm -v /var/run/docker.sock:/var/run/docker.sock wagoodman/dive"
dive <ACCOUNT>.dkr.ecr.<REGION>.amazonaws.com/<APP_IDENT>_repository:latest
```

## How to view image architecture and metadata

After logging in to ECR (see above), run `docker pull` and `docker inspect` with your repository URL.

# Appendix

## Product Structure

```
project-name/
├── cmd/                  # Main applications for this project
│   ├── app1/
│   │   └── main.go       # Entry point for app1
│   └── app2/
│       └── main.go       # Entry point for app2 (if multiple binaries)
├── pkg/                  # Library code that's safe to be imported by other projects
│   ├── utils/            # Reusable utility functions
│   ├── errors/           # Centralized error handling
│   └── logger/           # Logging utilities
├── internal/             # Private application code (not importable outside this project)
│   ├── app/              # Application-specific code (business logic)
│   ├── config/           # Configuration handling
│   ├── db/               # Database access logic
│   ├── server/           # HTTP server setup
│   └── routes/           # Router and route handlers
├── api/                  # API definitions (Swagger/OpenAPI, gRPC, etc.)
│   └── openapi.yaml      # Example: OpenAPI spec file
├── migrations/           # Database migration files (if using SQL-based DBs)
├── web/                  # Static assets for a web UI, if applicable
│   ├── html/
│   ├── css/
│   └── js/
├── test/                 # Additional external test data and helpers
│   ├── integration/      # Integration tests
│   └── e2e/              # End-to-end tests
├── vendor/               # Optional: vendored dependencies (auto-managed by `go mod vendor`)
├── scripts/              # Helper scripts (build, run, CI/CD)
│   ├── build.sh
│   └── test.sh
├── Makefile              # Build and management commands
├── go.mod                # Go module definition
├── go.sum                # Go module dependencies checksum
└── README.md             # Project overview and documentation
```

## Security defaults

- **Network:** tasks accept traffic only from the load balancer. They can reach port 443 anywhere and everything inside the VPC. Open other ports with `TASK_EXTRA_EGRESS_RULES`.
- **Public API:** `ecs_api_service` is open to the internet and the starter routes have no authentication. Limit callers with `API_ALLOWED_CIDRS`, or add authentication in the app. Set `API_DOMAIN` too: with it, HTTP redirects to HTTPS; without it, the API is plain HTTP.
- **AWS access:** the task can read secrets named `${APP_IDENT}/*` and has no S3 access. Grant more by name with `TASK_SECRET_ARNS` and `TASK_S3_BUCKETS`.
- **Container user:** the app runs as the non-root user `app`.
- **Images:** base images are pinned to a version, and the Docker build token for private packages is passed as a BuildKit secret, so it never lands in an image layer or a Terraform plan.
- **Logs:** CloudWatch logs are kept for `LOG_RETENTION_DAYS` (default 90).
- **Providers:** `terraform/main/.terraform.lock.hcl` is committed so every machine uses the same provider builds. After changing a version constraint, refresh it with:

  ```bash
  cd terraform/main && terraform init -backend=false -upgrade && terraform providers lock -platform=linux_amd64 -platform=linux_arm64 -platform=darwin_amd64 -platform=darwin_arm64 -platform=windows_amd64
  ```

## Encryption defaults

- **Load balancer:** `ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09`: TLS 1.3 and 1.2 with forward-secret ciphers only, plus hybrid post-quantum (ML-KEM) key exchange for clients that offer it.
- **Outbound calls:** Go 1.24 and later offer post-quantum key exchange (X25519MLKEM768) by default. Keep the `go` line in `go.mod` at 1.24 or higher and do not set `CurvePreferences`.
- **At rest:** the ECR repository and the SQS queue are encrypted with AES-256, set explicitly in Terraform. Images are scanned on push.
