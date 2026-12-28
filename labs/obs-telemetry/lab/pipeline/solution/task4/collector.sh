#!/bin/sh
# Task 4: a Grafana dashboard with one panel: each SR Linux link's rate in Mbit/s, both directions
cat > /var/lib/grafana/dashboards/links.json <<'J'
{
  "uid": "tel-links",
  "title": "Links from gNMI",
  "schemaVersion": 39,
  "time": {"from": "now-15m", "to": "now"},
  "refresh": "10s",
  "panels": [
    {"id": 1, "type": "timeseries", "title": "Link rate, Mbit/s",
     "gridPos": {"x": 0, "y": 0, "w": 24, "h": 10},
     "datasource": {"type": "prometheus", "uid": "prometheus"},
     "fieldConfig": {"defaults": {"unit": "Mbits"}, "overrides": []},
     "targets": [
       {"refId": "A", "expr": "rate(gnmic_out_octets[30s]) * 8 / 1e6", "legendFormat": "{{source}} {{interface_name}} out"},
       {"refId": "B", "expr": "rate(gnmic_in_octets[30s]) * 8 / 1e6", "legendFormat": "{{source}} {{interface_name}} in"}
     ]}
  ]
}
J
sleep 12
