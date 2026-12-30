# Task 3 (siem): Grafana Alloy tails the three files the collector writes and ships every line to Loki,
# with a job label (which source) and a host label (which device sent it)
mkdir -p /etc/alloy /var/lib/alloy
cat > /etc/alloy/config.alloy <<'ALLOY'
// Alloy on siem: tail the three files the collector writes and push every line to Loki.
// One loki.source.file per source. In each target, __path__ is the file to read (it isn't stored);
// job and host become the labels of the line's stream. file_match checks for the file every 10 s, so a
// file the collector hasn't written yet is read as soon as it appears.
loki.source.file "firewall" {
  targets    = [{__path__ = "/var/log/remote/fw1/firewall.json", job = "firewall", host = "fw1"}]
  file_match {
    enabled = true
  }
  forward_to = [loki.write.siem.receiver]
}

loki.source.file "suricata" {
  targets    = [{__path__ = "/var/log/remote/ids/suricata.json", job = "suricata", host = "ids"}]
  file_match {
    enabled = true
  }
  forward_to = [loki.write.siem.receiver]
}

loki.source.file "auth" {
  targets    = [{__path__ = "/var/log/remote/srv1/auth.log", job = "auth", host = "srv1"}]
  file_match {
    enabled = true
  }
  forward_to = [loki.write.siem.receiver]
}

// Where to push: Loki's push address on siem itself
loki.write "siem" {
  endpoint {
    url = "http://127.0.0.1:3100/loki/api/v1/push"
  }
}
ALLOY
pkill -x alloy 2>/dev/null; for i in $(seq 50); do pgrep -x alloy >/dev/null || break; sleep 0.2; done
nohup alloy run --server.http.listen-addr=127.0.0.1:12345 --storage.path=/var/lib/alloy --disable-reporting \
  /etc/alloy/config.alloy >/var/log/alloy.log 2>&1 &
sleep 5
