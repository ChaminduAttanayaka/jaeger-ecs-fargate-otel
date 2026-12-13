# Jaeger on ECS Fargate with an OpenTelemetry Collector sidecar

[![ci](https://github.com/ChaminduAttanayaka/jaeger-ecs-fargate-otel/actions/workflows/ci.yml/badge.svg)](https://github.com/ChaminduAttanayaka/jaeger-ecs-fargate-otel/actions/workflows/ci.yml)

Distributed tracing for workloads on Amazon EKS (here, WSO2 Micro Integrator), with Jaeger v2 running as a single Amazon ECS Fargate task, Badger storage on Amazon EFS, the UI behind an internal ALB and OTLP ingestion through an internal NLB.

An OpenTelemetry Collector sidecar in the same task gives every MI deployment its own service name in Jaeger. WSO2 MI cannot set its own `service.name`, but it can send a custom header, so the collector copies the `x-client` header into `service.name` before the span reaches Jaeger.

This is the setup I run in a non-production environment, with account IDs, domains, network IDs and client names replaced by placeholders.

## Architecture

```mermaid
flowchart LR
    subgraph EKS["Amazon EKS"]
      MI1[WSO2 MI: x-client=orders-mi]
      MI2[WSO2 MI: x-client=billing-mi]
    end
    MI1 & MI2 -->|OTLP gRPC :4317| NLB[Internal NLB, TCP 4317]
    subgraph TASK["ECS Fargate task (one task, awsvpc)"]
      COL[OTel Collector contrib: service.name from x-client] -->|127.0.0.1:14317| J[Jaeger v2: OTLP receiver, query, Badger]
    end
    NLB --> COL
    J --> EFS[(Amazon EFS access point /jaeger-data, uid 10001)]
    U((Engineers)) -->|HTTPS| ALB[Internal ALB, health check :13133/status] -->|:16686| J
    J -.-> CW[(CloudWatch Logs /ecs/jaeger)]
    COL -.-> CW
```

## Why it is built this way

| Decision | Reason |
| --- | --- |
| One task, `minimumHealthyPercent=0` and `maximumPercent=100` | Badger allows a single writer. Two tasks on the same EFS data would corrupt it. |
| AZ rebalancing off | Rebalancing starts a second task, which breaks the single-writer rule. |
| Collector sidecar instead of a Jaeger processor | The Jaeger 2.23.0 binary does not include the `resource` processor. The contrib collector does. |
| Jaeger OTLP gRPC on `127.0.0.1:14317` | The collector owns 4317 in the shared network namespace, so Jaeger listens only on localhost. |
| Collector `telemetry.metrics.level: none` | Both containers otherwise bind `127.0.0.1:8888` and the second one crashes. |
| Collector config in `OTEL_CONFIG` | No custom collector image to build or patch. The YAML file in this repo is the single source. |
| NLB for OTLP, ALB for the UI | gRPC ingest needs plain TCP. The UI gets HTTPS and host-based routing on an existing ALB. |
| EFS access point with uid/gid 10001 | The Jaeger image runs as 10001. The access point creates `/jaeger-data` owned by that user. |

## Repository layout

```text
.
├── jaeger/                  Dockerfile and Jaeger v2 config.yaml
├── otel-collector/          Collector config (passed to ECS through OTEL_CONFIG) and an optional Dockerfile
├── ecs/
│   ├── task-definition.template.json
│   ├── efs-access-point.json
│   └── iam/                 Trust policy and least-privilege task role policy
├── wso2-mi/                 deployment.toml settings and the key-mappings fix
├── scripts/
│   ├── render-task-definition.sh   Template + collector config -> task definition
│   ├── create-service.sh           One-time ECS service creation
│   ├── deploy.sh                   Register a revision and roll it out
│   └── patch-key-mappings.sh       Add the opentelemetry.* mappings to MI
├── tests/e2e.sh             Runs both containers and checks the service rename
└── docs/                    Setup guide, WSO2 MI notes, troubleshooting
```

## Quick start

The full walkthrough, including the EFS, IAM, load balancer and DNS steps, is in [docs/setup.md](docs/setup.md). The short version:

```bash
# 1. Build and push the Jaeger image
docker build -t "$JAEGER_IMAGE" jaeger/ && docker push "$JAEGER_IMAGE"

# 2. Render the task definition from the template and the collector config
export ACCOUNT_ID=123456789012 AWS_REGION=ap-southeast-1 \
  EFS_FILE_SYSTEM_ID=fs-... EFS_ACCESS_POINT_ID=fsap-... \
  JAEGER_IMAGE=... COLLECTOR_IMAGE=otel/opentelemetry-collector-contrib:0.167.0
./scripts/render-task-definition.sh

# 3. First time: register it and create the service. Later: just deploy.
CLUSTER=observability ./scripts/deploy.sh
```

Then point each MI at the NLB and give it a unique `x-client` value, as described in [docs/wso2-mi.md](docs/wso2-mi.md).

## Testing

CI runs on every push and pull request:

| Check | What it proves |
| --- | --- |
| yamllint, ShellCheck, `jq` | Configs and scripts are well formed |
| Task definition render | The template renders with no placeholders left and embeds the collector config |
| `otelcol validate` | The collector config is valid for the contrib build in use |
| End-to-end test | Jaeger and the collector start together without port clashes, and traces sent with `x-client: orders-mi` and `x-client: billing-mi` appear as two separate Jaeger services |

Run the end-to-end test locally with Docker:

```bash
./tests/e2e.sh
```

## Lessons learned

The setup took a long troubleshooting session. The useful parts are in [docs/troubleshooting.md](docs/troubleshooting.md): IAM trust principals, the EFS access point, a subnet with no ECR route, Badger's single writer, why the OpenTelemetry Java agent saw nothing in MI, and the missing `key-mappings.json` entries.

## License

[MIT](LICENSE)
