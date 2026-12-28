# back's SDK sends OTLP over HTTP; the Collector takes that on port 4318 (4317 is OTLP over gRPC, and nothing listens there)
sed -i 's|^OTEL_EXPORTER_OTLP_ENDPOINT=.*|OTEL_EXPORTER_OTLP_ENDPOINT=http://obs:4318|' /etc/shop.env
shop restart
