#!/usr/bin/env bash
# One-time creation of the ECS service behind an ALB (UI on 16686) and an NLB (OTLP gRPC on 4317).
#
# Required: CLUSTER SUBNET_IDS (comma separated) SECURITY_GROUP_ID
#           UI_TARGET_GROUP_ARN (ALB, HTTP 16686, health check port 13133 path /status)
#           OTLP_TARGET_GROUP_ARN (NLB, TCP 4317)
#           TASK_DEFINITION (family:revision)
set -euo pipefail

: "${CLUSTER:?}" "${SUBNET_IDS:?}" "${SECURITY_GROUP_ID:?}" "${UI_TARGET_GROUP_ARN:?}" "${OTLP_TARGET_GROUP_ARN:?}" "${TASK_DEFINITION:?}"
SERVICE="${SERVICE:-jaeger}"

aws ecs create-service \
  --cluster "$CLUSTER" \
  --service-name "$SERVICE" \
  --task-definition "$TASK_DEFINITION" \
  --desired-count 1 \
  --launch-type FARGATE \
  --platform-version LATEST \
  --enable-execute-command \
  --availability-zone-rebalancing DISABLED \
  --deployment-configuration 'minimumHealthyPercent=0,maximumPercent=100,deploymentCircuitBreaker={enable=true,rollback=true}' \
  --network-configuration "awsvpcConfiguration={subnets=[${SUBNET_IDS}],securityGroups=[${SECURITY_GROUP_ID}],assignPublicIp=DISABLED}" \
  --load-balancers \
    "targetGroupArn=${UI_TARGET_GROUP_ARN},containerName=jaeger,containerPort=16686" \
    "targetGroupArn=${OTLP_TARGET_GROUP_ARN},containerName=jaeger,containerPort=4317" \
  --health-check-grace-period-seconds 120 \
  --query 'service.[serviceName,status]' --output text
