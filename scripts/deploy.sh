#!/usr/bin/env bash
# Registers a new task definition revision and rolls it out to the Jaeger service.
# Badger allows a single writer, so the service runs exactly one task and is updated
# with minimumHealthyPercent=0 / maximumPercent=100 (old task stops before the new one starts).
#
# Required: CLUSTER SERVICE plus everything render-task-definition.sh needs
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
: "${CLUSTER:?set CLUSTER}"
: "${SERVICE:=jaeger}"

"$ROOT/scripts/render-task-definition.sh"

revision_arn="$(aws ecs register-task-definition \
  --cli-input-json "file://$ROOT/build/task-definition.json" \
  --query 'taskDefinition.taskDefinitionArn' --output text)"
echo "Registered $revision_arn"

aws ecs update-service \
  --cluster "$CLUSTER" \
  --service "$SERVICE" \
  --task-definition "$revision_arn" \
  --deployment-configuration 'minimumHealthyPercent=0,maximumPercent=100,deploymentCircuitBreaker={enable=true,rollback=true}' \
  --query 'service.deployments[0].[status,taskDefinition]' --output text

echo "Waiting for the service to become stable..."
aws ecs wait services-stable --cluster "$CLUSTER" --services "$SERVICE"
echo "Deployed. Check the logs with: aws logs tail ${LOG_GROUP:-/ecs/jaeger} --since 10m"
