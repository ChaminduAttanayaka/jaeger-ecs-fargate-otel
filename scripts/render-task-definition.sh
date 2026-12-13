#!/usr/bin/env bash
# Renders ecs/task-definition.template.json into a deployable task definition.
# The collector config is embedded from otel-collector/config.yaml, so the YAML file
# stays the single source of truth.
#
# Required: ACCOUNT_ID AWS_REGION EFS_FILE_SYSTEM_ID EFS_ACCESS_POINT_ID JAEGER_IMAGE COLLECTOR_IMAGE
# Optional: EXECUTION_ROLE_NAME (ecsTaskExecutionRole) TASK_ROLE_NAME (jaeger-task-role)
#           LOG_GROUP (/ecs/jaeger) OUT (build/task-definition.json)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export EXECUTION_ROLE_NAME="${EXECUTION_ROLE_NAME:-ecsTaskExecutionRole}"
export TASK_ROLE_NAME="${TASK_ROLE_NAME:-jaeger-task-role}"
export LOG_GROUP="${LOG_GROUP:-/ecs/jaeger}"
OUT="${OUT:-$ROOT/build/task-definition.json}"

for var in ACCOUNT_ID AWS_REGION EFS_FILE_SYSTEM_ID EFS_ACCESS_POINT_ID JAEGER_IMAGE COLLECTOR_IMAGE; do
  if [[ -z "${!var:-}" ]]; then
    echo "ERROR: $var is not set" >&2
    exit 1
  fi
done

command -v jq >/dev/null || { echo "ERROR: jq is required" >&2; exit 1; }

mkdir -p "$(dirname "$OUT")"

# Replace ${VAR} placeholders from the environment, then embed the collector config.
jq --rawfile cfg "$ROOT/otel-collector/config.yaml" '
  def subst: gsub("\\$\\{(?<v>[A-Z_]+)\\}"; (env[.v] // ("${" + .v + "}")));
  walk(if type == "string" then subst else . end)
  | (.containerDefinitions[] | select(.name == "otel-collector") | .environment[] | select(.name == "OTEL_CONFIG") | .value) = $cfg
' "$ROOT/ecs/task-definition.template.json" \
  > "$OUT"

if grep -q '\${\|__OTEL_CONFIG__' "$OUT"; then
  echo "ERROR: unrendered placeholder left in $OUT" >&2
  exit 1
fi

echo "Rendered $OUT"
