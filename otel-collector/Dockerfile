# Optional: a collector image with the config baked in.
# The default deployment does not need this. It runs the stock contrib image and
# passes otel-collector/config.yaml through the OTEL_CONFIG environment variable.
ARG OTELCOL_VERSION=0.167.0
FROM otel/opentelemetry-collector-contrib:${OTELCOL_VERSION}

# The contrib image already starts with --config=/etc/otelcol-contrib/config.yaml
COPY config.yaml /etc/otelcol-contrib/config.yaml
