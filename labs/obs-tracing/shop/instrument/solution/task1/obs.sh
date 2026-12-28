# Task 1: start the OpenTelemetry Collector with /etc/otel/collector.yaml (once)
otelcol-k8s validate --config /etc/otel/collector.yaml
pidof otelcol-k8s >/dev/null || { nohup otelcol-k8s --config /etc/otel/collector.yaml > /var/log/otel/collector.log 2>&1 & }
sleep 2
ss -ltn | grep ':4318 '
