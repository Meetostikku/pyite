ip addr add 192.168.1.10/24 dev eth1
ip route replace 10.0.0.0/8 via 192.168.1.1
ip -6 route del default dev eth0 2>/dev/null

# Grafana and Alertmanager come baked into the host image (images/host), with Prometheus: the lab
# never downloads at start (no internet at runtime). An image built before them says so and stops.
apk info -e grafana >/dev/null 2>&1 && apk info -e alertmanager >/dev/null 2>&1 || {
  echo "monitor.sh: grafana or alertmanager is missing from this pyite/host image; rebuild it (images/host)" >&2
  exit 1
}
mkdir -p /etc/prometheus/rules /var/lib/prometheus /etc/alertmanager /var/lib/alertmanager \
  /etc/grafana/provisioning/datasources /etc/grafana/provisioning/dashboards \
  /var/lib/grafana/dashboards /var/log/grafana

# Grafana's settings for this lab. The admin password is a lab-only test credential.
cat > /etc/grafana/grafana.ini <<'INI'
[server]
http_addr = 127.0.0.1
http_port = 3000
[paths]
data = /var/lib/grafana
logs = /var/log/grafana
provisioning = /etc/grafana/provisioning
[security]
admin_user = admin
admin_password = pyite-lab
[analytics]
reporting_enabled = false
check_for_updates = false
check_for_plugin_updates = false
[news]
news_feed_enabled = false
INI

# prom QUERY: ask the local Prometheus and print each answer as "labels  value"
cat > /usr/local/bin/prom <<'SH'
#!/bin/sh
curl -s --get --data-urlencode "query=$1" http://127.0.0.1:9090/api/v1/query \
  | jq -r 'if .status != "success" then "error: \(.error)" else .data.result[]? | "\(.metric | to_entries | map("\(.key)=\(.value)") | join(" "))  \(.value[1])" end'
SH
# gapi PATH [curl options]: call Grafana's HTTP API as the lab's admin user
cat > /usr/local/bin/gapi <<'SH'
#!/bin/sh
p=$1; shift
curl -s -u admin:pyite-lab -H 'Content-Type: application/json' "$@" "http://127.0.0.1:3000$p"
SH
# pager: a stand-in for a paging service. It accepts Alertmanager's webhook POSTs on
# 127.0.0.1:9099 and appends each one, as one line of JSON, to /var/log/pager.jsonl.
cat > /usr/local/bin/pager <<'PY'
#!/usr/bin/env python3
import http.server, json, time
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        with open("/var/log/pager.jsonl", "a") as f:
            for a in body["alerts"]:
                f.write(json.dumps({"received": time.strftime("%H:%M:%S"), "status": a["status"],
                                    "alertname": a["labels"].get("alertname"), "labels": a["labels"],
                                    "summary": a["annotations"].get("summary", "")}) + "\n")
        self.send_response(200); self.end_headers()
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", 9099), H).serve_forever()
PY
chmod +x /usr/local/bin/prom /usr/local/bin/gapi /usr/local/bin/pager
