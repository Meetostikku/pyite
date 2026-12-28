# Task 4: tail sampling in the Collector: keep every trace with an error or slower than 200 ms, and 1 in 10 of the rest
cat > /etc/otel/collector.yaml <<'YAML'
# The OpenTelemetry Collector on obs, with tail sampling: it holds each trace for 5 seconds after its
# first span, then keeps it if any policy says so.
receivers:
  otlp:
    protocols:
      http:
        endpoint: 0.0.0.0:4318
processors:
  tail_sampling:
    decision_wait: 5s
    policies:
      - name: errors
        type: status_code
        status_code: {status_codes: [ERROR]}
      - name: slow
        type: latency
        latency: {threshold_ms: 200}
      - name: one-in-ten
        type: probabilistic
        probabilistic: {sampling_percentage: 10}
exporters:
  otlp_grpc/jaeger:
    endpoint: 127.0.0.1:14317
    tls:
      insecure: true
service:
  pipelines:
    traces:
      receivers: [otlp]
      processors: [tail_sampling]
      exporters: [otlp_grpc/jaeger]
YAML
otelcol-k8s validate --config /etc/otel/collector.yaml
kill $(pidof otelcol-k8s) 2>/dev/null; sleep 1
nohup otelcol-k8s --config /etc/otel/collector.yaml > /var/log/otel/collector.log 2>&1 &
sleep 3
