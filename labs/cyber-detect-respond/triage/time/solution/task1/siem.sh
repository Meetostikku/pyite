# Task 1 (siem): every line keeps the time written in it. The firewall's and the IDS's JSON carry a full
# time with its offset from UTC; srv1's syslog line has no year and no zone, so Promtail is told the zone
# srv1's clock keeps.
cat > /etc/promtail/promtail.yaml <<'YML'
server:
  disable: true
positions:
  filename: /var/lib/promtail/positions.yaml
clients:
  - url: http://127.0.0.1:3100/loki/api/v1/push
scrape_configs:
  - job_name: firewall
    static_configs:
      - targets: [localhost]
        labels: {job: firewall, host: fw1, __path__: /var/log/remote/fw1/firewall.json}
    pipeline_stages:
      - json:
          expressions: {time: timestamp, src_ip: src_ip}
      - timestamp:
          source: time
          format: "2006-01-02T15:04:05.999999-0700"
  - job_name: suricata
    static_configs:
      - targets: [localhost]
        labels: {job: suricata, host: ids, __path__: /var/log/remote/ids/suricata.json}
    pipeline_stages:
      - json:
          expressions: {time: timestamp, src_ip: src_ip}
      - timestamp:
          source: time
          format: "2006-01-02T15:04:05.999999-0700"
  - job_name: auth
    static_configs:
      - targets: [localhost]
        labels: {job: auth, host: srv1, __path__: /var/log/remote/srv1/auth.log}
    pipeline_stages:
      - regex:
          expression: '^(?P<time>[A-Z][a-z]{2} [ 0-9][0-9] [0-9]{2}:[0-9]{2}:[0-9]{2}) '
      - regex:
          expression: ' from (?P<src_ip>[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+) port '
      - timestamp:
          source: time
          format: "Jan _2 15:04:05"
          location: America/Chicago
YML
pkill -x promtail 2>/dev/null; for i in $(seq 50); do pgrep -x promtail >/dev/null || break; sleep 0.2; done
nohup promtail -config.file=/etc/promtail/promtail.yaml >/var/log/promtail.log 2>&1 &
sleep 5
