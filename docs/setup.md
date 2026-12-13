# Setup guide

All commands use these variables. Replace the values with your own.

```bash
export AWS_REGION=ap-southeast-1
export ACCOUNT_ID=123456789012
export CLUSTER=observability
export VPC_ID=vpc-...
export SUBNET_IDS=subnet-aaa,subnet-bbb      # private subnets with a route to ECR
export EFS_FILE_SYSTEM_ID=fs-...
export JAEGER_IMAGE=$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/jaeger:2.23.0-1
export COLLECTOR_IMAGE=otel/opentelemetry-collector-contrib:0.167.0
```

## 1. Log group

```bash
aws logs create-log-group --log-group-name /ecs/jaeger
aws logs put-retention-policy --log-group-name /ecs/jaeger --retention-in-days 30
```

## 2. EFS access point

The EFS file system needs a mount target in each task subnet, and its security group must allow NFS (TCP 2049) from the task security group.

```bash
envsubst < ecs/efs-access-point.json > /tmp/ap.json
aws efs create-access-point --cli-input-json file:///tmp/ap.json \
  --query AccessPointId --output text
export EFS_ACCESS_POINT_ID=fsap-...
```

## 3. IAM roles

```bash
aws iam create-role --role-name jaeger-task-role \
  --assume-role-policy-document file://ecs/iam/ecs-tasks-trust-policy.json
envsubst < ecs/iam/jaeger-task-role-policy.json > /tmp/task-policy.json
aws iam put-role-policy --role-name jaeger-task-role \
  --policy-name jaeger-efs-and-exec --policy-document file:///tmp/task-policy.json
```

The task execution role (`ecsTaskExecutionRole` by default) needs `AmazonECSTaskExecutionRolePolicy` and the same trust policy.

## 4. Images

```bash
aws ecr create-repository --repository-name jaeger
aws ecr get-login-password | docker login --username AWS --password-stdin "$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com"
docker build --platform linux/amd64 -t "$JAEGER_IMAGE" jaeger/
docker push "$JAEGER_IMAGE"
```

If you mirror the collector into ECR, check it is a contrib build first:

```bash
docker run --rm "$COLLECTOR_IMAGE" components | grep -i resource
```

## 5. Security group for the task

| Port | From | Purpose |
| --- | --- | --- |
| 16686 | ALB security group | UI |
| 13133 | ALB security group | Health check |
| 4317 | NLB subnet CIDRs (or the EKS pod CIDR with client IP preservation on) | OTLP gRPC from MI |

## 6. Load balancers and DNS

- **UI:** target group, type IP, HTTP 16686, health check port 13133 path `/status`. Add a host-based rule on an internal HTTPS ALB, for example `jaeger.example.internal`.
- **Ingest:** target group, type IP, TCP 4317, on an internal NLB with a TCP 4317 listener, for example `jaeger-otlp.example.internal`.
- Create both records in a private hosted zone associated with the VPCs that need them, including the EKS VPC.

## 7. Task definition and service

```bash
./scripts/render-task-definition.sh
aws ecs register-task-definition --cli-input-json file://build/task-definition.json \
  --query 'taskDefinition.[family,revision]' --output text

TASK_DEFINITION=jaeger:1 \
SECURITY_GROUP_ID=sg-... \
UI_TARGET_GROUP_ARN=arn:aws:elasticloadbalancing:... \
OTLP_TARGET_GROUP_ARN=arn:aws:elasticloadbalancing:... \
./scripts/create-service.sh
```

## 8. Verify

```bash
aws logs tail /ecs/jaeger --since 10m | grep -i -E "ready|error|address already"
curl -s https://jaeger.example.internal/api/v3/services | jq .
```

Both containers should report "Everything is ready". Then configure the MI deployments ([wso2-mi.md](wso2-mi.md)).

## Updating

Change the configs, build a new Jaeger image tag if `jaeger/config.yaml` changed, update `JAEGER_IMAGE`, and run:

```bash
./scripts/deploy.sh
```

The circuit breaker rolls back automatically if the new task does not become healthy.
