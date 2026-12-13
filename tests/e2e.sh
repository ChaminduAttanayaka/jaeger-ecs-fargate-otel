#!/usr/bin/env bash
# End-to-end test of the task layout on a single Docker host:
#   - Jaeger and the collector share one network namespace, like containers in one awsvpc ECS task
#   - traces are sent to 4317 with an x-client header, like WSO2 MI does
#   - each header value must appear as its own service in the Jaeger API, and the
#     service.name set by the sender must be replaced
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COLLECTOR_IMAGE="${COLLECTOR_IMAGE:-otel/opentelemetry-collector-contrib:0.167.0}"
TELEMETRYGEN_IMAGE="${TELEMETRYGEN_IMAGE:-ghcr.io/open-telemetry/opentelemetry-collector-contrib/telemetrygen:latest}"
DATA_DIR="$(mktemp -d)"
chmod 777 "$DATA_DIR"

cleanup() {
  docker logs jaeger-e2e > "$ROOT/jaeger-e2e.log" 2>&1 || true
  docker logs collector-e2e > "$ROOT/collector-e2e.log" 2>&1 || true
  docker rm -f collector-e2e jaeger-e2e >/dev/null 2>&1 || true
  # Badger files are owned by the container user (10001)
  docker run --rm -v "$DATA_DIR:/d" alpine:3.20 sh -c "rm -rf /d/*" >/dev/null 2>&1 || true
  rm -rf "$DATA_DIR" 2>/dev/null || true
}
trap cleanup EXIT

echo "== Build the Jaeger image"
docker build -q -t jaeger-e2e:test "$ROOT/jaeger"

echo "== Start Jaeger (owns the network namespace and published ports)"
docker run -d --name jaeger-e2e \
  -p 4317:4317 -p 16686:16686 -p 13133:13133 \
  -v "$DATA_DIR:/badger/data" \
  jaeger-e2e:test >/dev/null

echo "== Start the collector sidecar in the same network namespace"
docker run -d --name collector-e2e --network container:jaeger-e2e \
  -e OTEL_CONFIG="$(cat "$ROOT/otel-collector/config.yaml")" \
  "$COLLECTOR_IMAGE" --config=env:OTEL_CONFIG >/dev/null

echo "== Wait for Jaeger health"
for _ in $(seq 1 60); do
  if curl -fsS http://localhost:13133/status >/dev/null 2>&1; then break; fi
  sleep 2
done
curl -fsS http://localhost:13133/status >/dev/null || { echo "Jaeger never became healthy"; exit 1; }
sleep 3
docker inspect -f '{{.State.Running}}' collector-e2e | grep -q true || { echo "collector exited"; exit 1; }

send() {
  local client="$1"
  docker run --rm --network host "$TELEMETRYGEN_IMAGE" traces \
    --otlp-insecure --otlp-endpoint localhost:4317 \
    --traces 5 --service sender-default-name \
    --otlp-header "x-client=\"${client}\"" >/dev/null 2>&1
}

echo "== Send traces as two different MI deployments"
send orders-mi
send billing-mi

echo "== Check the services Jaeger reports"
services=""
for _ in $(seq 1 30); do
  services="$(curl -fsS http://localhost:16686/api/v3/services | jq -r '.services[]?' | sort | tr '\n' ' ')"
  [[ "$services" == *orders-mi* && "$services" == *billing-mi* ]] && break
  sleep 2
done
echo "Services: $services"

[[ "$services" == *orders-mi* ]] || { echo "FAIL: orders-mi missing"; exit 1; }
[[ "$services" == *billing-mi* ]] || { echo "FAIL: billing-mi missing"; exit 1; }
[[ "$services" != *sender-default-name* ]] || { echo "FAIL: service.name was not replaced"; exit 1; }

echo "PASS: each x-client header became its own Jaeger service"
