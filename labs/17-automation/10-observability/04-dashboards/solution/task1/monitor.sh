# Task 1: create the Routers dashboard through Grafana's HTTP API
cat > /root/routers.json <<'JSON'
{
  "uid": "routers",
  "title": "Routers",
  "time": {"from": "now-15m", "to": "now"},
  "refresh": "10s",
  "schemaVersion": 39,
  "templating": {"list": [{
    "name": "router", "label": "Router", "type": "query",
    "datasource": {"type": "prometheus", "uid": "prom"},
    "query": {"query": "label_values(up{job=\"routers\"}, router)", "refId": "routerVar"},
    "definition": "label_values(up{job=\"routers\"}, router)",
    "refresh": 1, "multi": true, "includeAll": true,
    "current": {"text": "All", "value": "$__all"}
  }]},
  "panels": [
    {"id": 1, "type": "timeseries", "title": "Traffic sent per interface",
     "gridPos": {"x": 0, "y": 0, "w": 16, "h": 9},
     "datasource": {"type": "prometheus", "uid": "prom"},
     "fieldConfig": {"defaults": {"unit": "bps"}, "overrides": []},
     "targets": [{"refId": "A",
       "expr": "instance_device:node_network_transmit_bits:rate1m{router=~\"$router\"}",
       "legendFormat": "{{router}} {{device}}"}]},
    {"id": 2, "type": "stat", "title": "BGP sessions up (r1's view)",
     "gridPos": {"x": 16, "y": 0, "w": 8, "h": 9},
     "datasource": {"type": "prometheus", "uid": "prom"},
     "fieldConfig": {"defaults": {"unit": "none"}, "overrides": []},
     "targets": [{"refId": "A", "expr": "sum(frr_bgp_peer_up)"}]}
  ]
}
JSON
jq '{dashboard: ., overwrite: true}' /root/routers.json | gapi /api/dashboards/db -X POST -d @-
echo
