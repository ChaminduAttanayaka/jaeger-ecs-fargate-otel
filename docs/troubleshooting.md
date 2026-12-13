# Troubleshooting and lessons learned

These are the problems hit while building this setup, in roughly the order they appeared, with the fix for each.

## ECS and IAM

**Task fails to start: role cannot be assumed.**
Both the task execution role and the task role must trust `ecs-tasks.amazonaws.com`. See [`ecs/iam/ecs-tasks-trust-policy.json`](../ecs/iam/ecs-tasks-trust-policy.json).

**`ResourceInitializationError` about the log group.**
The `awslogs` driver does not create the log group. Create it once:

```bash
aws logs create-log-group --log-group-name /ecs/jaeger
aws logs put-retention-policy --log-group-name /ecs/jaeger --retention-in-days 30
```

**Image pull times out in one Availability Zone only.**
One of the task subnets had no route to ECR (no NAT gateway route and no ECR VPC endpoints). Check the route table of every subnet in the service's network configuration, or add the `ecr.api`, `ecr.dkr` and S3 gateway endpoints.

## EFS and Badger

**Jaeger crashes with permission denied on `/badger/data`.**
Mounting the EFS root gives a directory owned by root, and the Jaeger image runs as uid 10001. Use an access point with a `RootDirectory.Path` subdirectory and `CreationInfo` owned by 10001, as in [`ecs/efs-access-point.json`](../ecs/efs-access-point.json). Without `CreationInfo`, EFS does not create the directory and the mount fails.

**A second task appears during deployment or rebalancing, then Badger errors.**
Badger takes a directory lock and allows one writer. Keep `desiredCount` at 1, use `minimumHealthyPercent=0` and `maximumPercent=100` so the old task stops first, and set AZ rebalancing to `DISABLED`. Expect a short ingestion gap during deploys.

**`stopTimeout`.** Set to 120 seconds so Badger can flush to EFS on shutdown.

## Ports inside one task

Containers in an `awsvpc` task share one network namespace, so they cannot bind the same port.

| Port | Owner | Clash seen |
| --- | --- | --- |
| 4317 | Collector | Jaeger also listened on 4317 until its OTLP gRPC moved to `127.0.0.1:14317` |
| 4318 | Jaeger | The collector's default config opens 4318, so always pass the config explicitly |
| 8888 | Jaeger | Both bind their internal metrics there. Set the collector's `service.telemetry.metrics.level: none` |

The task definition keeps a 4317 port mapping on the `jaeger` container. ECS uses it only to register the NLB target with the task IP, and the collector is what actually answers on that port.

## Service names in Jaeger

**Every MI shows up under the same service name.**
WSO2 MI sets its own `service.name` and has no setting to change it. It can send custom headers through `[[opentelemetry.properties]]`, so each MI sends `x-client`, and the collector's `resource` processor copies it into `service.name`. The OTLP receiver needs `include_metadata: true` for `from_context` to see the header.

**The Jaeger binary rejects the `resource` processor.**
Jaeger 2.23.0 is built with a limited set of collector components. That is why the rename runs in a contrib collector sidecar. Check any collector image with:

```bash
docker run --rm <collector-image> components | grep -i resource
```

## WSO2 Micro Integrator

**The OpenTelemetry Java agent produced no spans for MI traffic.**
The agent does not instrument MI's Synapse NIO transport. Use MI's built-in `[opentelemetry]` tracing instead of the Java agent.

**`[opentelemetry]` in `deployment.toml` has no effect, and `wso2-mi-open-telemetry.log` stays empty.**
The image's `key-mappings.json` had no `opentelemetry.*` entries, so the TOML values never reached `conf/synapse.properties`, which kept `opentelemetry.enable = false`. Add the three mappings with [`scripts/patch-key-mappings.sh`](../scripts/patch-key-mappings.sh) and check the generated file:

```bash
grep -n -i telemetry /home/wso2carbon/wso2mi-4.2.0/conf/synapse.properties
# expect opentelemetry.enable = true and your opentelemetry.url
```

**MI fails to start the tracer with no clear error.**
At least one `[[opentelemetry.properties]]` block is required. It must come directly after the `[opentelemetry]` keys.

**Traces are huge (around 170 spans each) and storage grows fast.**
Set `stat.tracer.collect_payloads = false` and `stat.tracer.collect_mediation_properties = false` unless you are debugging a specific flow.

## Quick checks

```bash
# Service state and recent events
aws ecs describe-services --cluster "$CLUSTER" --services jaeger \
  --query 'services[0].[deployments[].[status,rolloutState,taskDefinition],events[:5].message]'

# Both containers should log "Everything is ready" and no "address already in use"
aws logs tail /ecs/jaeger --since 10m | grep -i -E "ready|error|address already"

# Services Jaeger knows about
curl -s https://jaeger.example.internal/api/v3/services | jq .
```
