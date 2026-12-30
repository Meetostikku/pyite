# Task 2 (siem): the same pipelines as Task 1, plus a stage.labels in each: the source address each
# pipeline extracted becomes the label src_ip, one name for it in all three sources.
cat > /etc/alloy/config.alloy <<'ALLOY'
// Alloy on siem: the same three sources, now each through a loki.process pipeline that stores the line
// at the time written in it, and makes the source address the label src_ip.
loki.source.file "firewall" {
  targets    = [{__path__ = "/var/log/remote/fw1/firewall.json", job = "firewall", host = "fw1"}]
  file_match {
    enabled = true
  }
  forward_to = [loki.process.firewall.receiver]
}

loki.process "firewall" {
  // ulogd's JSON: take two fields out of the object
  stage.json {
    expressions = {time = "timestamp", src_ip = "src_ip"}
  }
  // the time with its offset from UTC, as Go's reference time 2006-01-02 15:04:05 -0700
  stage.timestamp {
    source = "time"
    format = "2006-01-02T15:04:05.999999-0700"
  }
  stage.labels {
    values = {src_ip = ""}
  }
  forward_to = [loki.write.siem.receiver]
}

loki.source.file "suricata" {
  targets    = [{__path__ = "/var/log/remote/ids/suricata.json", job = "suricata", host = "ids"}]
  file_match {
    enabled = true
  }
  forward_to = [loki.process.suricata.receiver]
}

loki.process "suricata" {
  stage.json {
    expressions = {time = "timestamp", src_ip = "src_ip"}
  }
  stage.timestamp {
    source = "time"
    format = "2006-01-02T15:04:05.999999-0700"
  }
  stage.labels {
    values = {src_ip = ""}
  }
  forward_to = [loki.write.siem.receiver]
}

loki.source.file "auth" {
  targets    = [{__path__ = "/var/log/remote/srv1/auth.log", job = "auth", host = "srv1"}]
  file_match {
    enabled = true
  }
  forward_to = [loki.process.auth.receiver]
}

loki.process "auth" {
  // syslog's stamp, such as "Dec 17 23:24:17": no year and no zone
  stage.regex {
    expression = `^(?P<time>[A-Z][a-z]{2} [ 0-9][0-9] [0-9]{2}:[0-9]{2}:[0-9]{2}) `
  }
  stage.regex {
    expression = ` from (?P<src_ip>[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+) port `
  }
  // the zone the stamp leaves out: srv1's clock keeps Chicago time
  stage.timestamp {
    source   = "time"
    format   = "Jan _2 15:04:05"
    location = "America/Chicago"
  }
  stage.labels {
    values = {src_ip = ""}
  }
  forward_to = [loki.write.siem.receiver]
}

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
