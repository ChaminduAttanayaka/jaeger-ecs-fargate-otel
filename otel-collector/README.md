# OpenTelemetry Collector sidecar

`config.yaml` is the single source of truth for the collector. There are two ways to run it.

## Option 1: stock image + OTEL_CONFIG (default)

The task definition runs the official contrib image and passes the config through an environment variable:

```json
"image": "otel/opentelemetry-collector-contrib:0.167.0",
"command": ["--config=env:OTEL_CONFIG"],
"environment": [{ "name": "OTEL_CONFIG", "value": "<contents of config.yaml>" }]
```

`scripts/render-task-definition.sh` copies `config.yaml` into `OTEL_CONFIG` for you. No image to build, and a config change is just a new task definition revision.

## Option 2: build your own image

Use this if you mirror images into ECR or prefer the config inside the image.

```bash
docker build -t "$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/otel-collector:0.167.0-1" otel-collector/
docker run --rm "$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/otel-collector:0.167.0-1" validate \
  --config=/etc/otelcol-contrib/config.yaml
docker push "$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/otel-collector:0.167.0-1"
```

Then set `COLLECTOR_IMAGE` to that image and, in the rendered task definition, remove the collector's `command` and `environment` entries so it uses the baked-in config.

## Use a contrib build

The `resource` processor that sets `service.name` from `x-client` exists only in the contrib distribution. Check any image before deploying:

```bash
docker run --rm <collector-image> components | grep -i resource
```
