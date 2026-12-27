# Task 2: keep the dashboard as code: export it to a file that Grafana provisions at start-up
gapi /api/dashboards/uid/routers | jq '.dashboard | del(.id, .version)' >/tmp/routers.json
[ -s /tmp/routers.json ] && jq -e .uid /tmp/routers.json >/dev/null && mv /tmp/routers.json /var/lib/grafana/dashboards/routers.json
cat > /etc/grafana/provisioning/dashboards/pyite.yaml <<'YML'
apiVersion: 1
providers:
  - name: pyite
    type: file
    allowUiUpdates: false
    options:
      path: /var/lib/grafana/dashboards
YML
gapi /api/dashboards/uid/routers -X DELETE; echo
pkill -x grafana; for i in $(seq 50); do pgrep -x grafana >/dev/null || break; sleep 0.2; done
grafana server --homepath /usr/share/grafana --config /etc/grafana/grafana.ini >/var/log/grafana/stdout.log 2>&1 &
for i in $(seq 60); do gapi /api/health | grep -q '"database": "ok"' && break; sleep 1; done
sleep 3
