cat > /var/lib/grafana/dashboards/web1-slo.json <<'JSON'
{
  "uid": "web1-slo",
  "title": "web1 SLO",
  "schemaVersion": 39,
  "refresh": "5s",
  "time": {"from": "now-30m", "to": "now"},
  "panels": [
    {"type": "stat", "title": "Error budget left (this lab's 6-hour period)",
     "gridPos": {"x": 0, "y": 0, "w": 8, "h": 8},
     "datasource": {"type": "prometheus", "uid": "prometheus"},
     "targets": [{"refId": "A", "expr": "slo:period_error_budget_remaining:ratio{sloth_service=\"web1\", sloth_slo=\"availability\"}"}],
     "fieldConfig": {"defaults": {"unit": "percentunit", "decimals": 1,
       "thresholds": {"mode": "absolute", "steps": [{"color": "red", "value": null}, {"color": "orange", "value": 0.25}, {"color": "green", "value": 0.5}]}}}},
    {"type": "timeseries", "title": "Error budget left, over time",
     "gridPos": {"x": 8, "y": 0, "w": 16, "h": 8},
     "datasource": {"type": "prometheus", "uid": "prometheus"},
     "targets": [{"refId": "A", "expr": "slo:period_error_budget_remaining:ratio{sloth_service=\"web1\", sloth_slo=\"availability\"}", "legendFormat": "budget left"}],
     "fieldConfig": {"defaults": {"unit": "percentunit"}}},
    {"type": "timeseries", "title": "Burn rate per window (error ratio / budget)",
     "gridPos": {"x": 0, "y": 8, "w": 24, "h": 9},
     "datasource": {"type": "prometheus", "uid": "prometheus"},
     "targets": [{"refId": "A", "expr": "{__name__=~\"slo:sli_error:ratio_rate.+\", sloth_service=\"web1\", sloth_window!=\"6h\"} / 0.01", "legendFormat": "{{sloth_window}}"}],
     "fieldConfig": {"defaults": {"unit": "x"}}}
  ]
}
JSON
