ARG JAEGER_VERSION=2.23.0
FROM jaegertracing/jaeger:${JAEGER_VERSION}

COPY config.yaml /etc/jaeger/config.yaml

CMD ["--config", "/etc/jaeger/config.yaml"]
