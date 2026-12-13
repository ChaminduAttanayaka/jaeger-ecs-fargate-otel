# Sending WSO2 Micro Integrator traces

Tested with WSO2 MI 4.2.0 on Amazon EKS. Do one MI deployment first, confirm it in Jaeger, then repeat for the others.

## 1. deployment.toml

Merge [`wso2-mi/deployment.toml`](../wso2-mi/deployment.toml) into the `deployment.toml` you build into the MI image:

- `url` points at the internal NLB's DNS name on port 4317.
- `x-client` must be unique per MI deployment. It becomes the service name in Jaeger.
- Keep exactly one `[mediation]` section, and keep the `[[opentelemetry.properties]]` block directly after the `[opentelemetry]` keys.

## 2. key-mappings.json

Many MI images ship a `key-mappings.json` without the `opentelemetry.*` entries, and then the `[opentelemetry]` section is silently ignored. Check first:

```bash
kubectl -n wso2 exec deploy/<mi-deployment> -- \
  grep -c '"opentelemetry\.' /home/wso2carbon/wso2mi-4.2.0/repository/resources/conf/key-mappings.json
```

If the count is 0, copy the file out, patch it and mount it back:

```bash
kubectl -n wso2 exec deploy/<mi-deployment> -- \
  cat /home/wso2carbon/wso2mi-4.2.0/repository/resources/conf/key-mappings.json > key-mappings.json
./scripts/patch-key-mappings.sh key-mappings.json

kubectl -n wso2 create configmap wso2mi-key-mappings \
  --from-file=key-mappings.json=./key-mappings.json --dry-run=client -o yaml | kubectl apply -f -
```

Add the mount from [`wso2-mi/key-mappings-configmap.yaml`](../wso2-mi/key-mappings-configmap.yaml) to the MI Deployment, or bake the patched file into the image. One ConfigMap can serve every MI deployment. The script rewrites the file through `jq`, so formatting and key order change, but the content is the same plus the three new keys.

## 3. Verify

```bash
# Generated config must show the values from deployment.toml
kubectl -n wso2 exec deploy/<mi-deployment> -- \
  grep -n -i telemetry /home/wso2carbon/wso2mi-4.2.0/conf/synapse.properties

# After a few requests, the tracer log should fill with spans
kubectl -n wso2 exec deploy/<mi-deployment> -- \
  tail -20 /home/wso2carbon/wso2mi-4.2.0/repository/logs/wso2-mi-open-telemetry.log
```

Then open the Jaeger UI and pick the MI's `x-client` value in the Service dropdown.

## 4. Network

The MI pods must reach the NLB on 4317:

- If EKS and ECS are in different VPCs, add peering or Transit Gateway routes and associate the private hosted zone with the EKS VPC.
- The Jaeger task's security group must allow TCP 4317 from the EKS pod or node CIDR. Fargate pods use the pod subnet CIDR.
- For an NLB with IP targets, client IP preservation is off by default for TCP, so traffic reaches the task from the NLB's private IPs. Allow the NLB subnets' CIDRs, or turn preservation on and allow the pod CIDR instead.
