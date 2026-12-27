# Task 2: Grafana starts with Prometheus already configured as its data source
cat > /etc/grafana/provisioning/datasources/prometheus.yaml <<'YML'
apiVersion: 1
datasources:
  - name: Prometheus
    uid: prom
    type: prometheus
    access: proxy
    url: http://127.0.0.1:9090
    isDefault: true
YML
if ! pgrep -x grafana >/dev/null; then
  grafana server --homepath /usr/share/grafana --config /etc/grafana/grafana.ini >/var/log/grafana/stdout.log 2>&1 &
fi
for i in $(seq 60); do gapi /api/health | grep -q '"database": "ok"' && break; sleep 1; done
