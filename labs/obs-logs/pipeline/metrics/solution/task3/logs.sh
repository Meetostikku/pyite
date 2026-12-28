# Task 3: a dashboard: the metric on top, the log lines behind it underneath
cat > /var/lib/grafana/dashboards/bgp.json <<'J'
{
  "uid": "bgp-sessions",
  "title": "BGP sessions",
  "schemaVersion": 39,
  "time": {"from": "now-1h", "to": "now"},
  "refresh": "30s",
  "panels": [
    {"id": 1, "type": "timeseries", "title": "Session changes in the last 5 minutes",
     "gridPos": {"x": 0, "y": 0, "w": 24, "h": 8},
     "datasource": {"type": "prometheus", "uid": "prometheus"},
     "targets": [{"refId": "A", "expr": "bgp:session_changes:count5m", "legendFormat": "{{host}} {{state}}"}]},
    {"id": 2, "type": "logs", "title": "The lines behind it",
     "gridPos": {"x": 0, "y": 8, "w": 24, "h": 10},
     "datasource": {"type": "loki", "uid": "loki"},
     "targets": [{"refId": "A", "expr": "{kind=\"session\"} |= \"ADJCHANGE\""}]}
  ]
}
J
sleep 12
