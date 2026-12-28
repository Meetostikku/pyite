# Task 3 (siem): Promtail tails the three files the collector writes and ships every line to Loki, with
# a job label (which source) and a host label (which device sent it)
cat > /etc/promtail/promtail.yaml <<'YML'
server:
  disable: true                  # no web page of its own; it only ships lines
positions:
  filename: /var/lib/promtail/positions.yaml   # how far it has read each file
clients:
  - url: http://127.0.0.1:3100/loki/api/v1/push
scrape_configs:
  - job_name: firewall
    static_configs:
      - targets: [localhost]
        labels: {job: firewall, host: fw1, __path__: /var/log/remote/fw1/firewall.json}
  - job_name: suricata
    static_configs:
      - targets: [localhost]
        labels: {job: suricata, host: ids, __path__: /var/log/remote/ids/suricata.json}
  - job_name: auth
    static_configs:
      - targets: [localhost]
        labels: {job: auth, host: srv1, __path__: /var/log/remote/srv1/auth.log}
YML
pkill -x promtail 2>/dev/null; for i in $(seq 50); do pgrep -x promtail >/dev/null || break; sleep 0.2; done
nohup promtail -config.file=/etc/promtail/promtail.yaml >/var/log/promtail.log 2>&1 &
sleep 5
