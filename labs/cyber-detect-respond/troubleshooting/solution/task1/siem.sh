# Task 1 (siem): the suricata pipeline reads the time the IDS wrote with its offset from UTC, as the firewall
# pipeline does: stage.json takes the whole timestamp field, and the format includes the offset (-0700).
python3 - <<'PY'
import re
p = "/etc/alloy/config.alloy"
c = open(p).read()
c = re.sub(r'^loki\.process "suricata" \{\n.*?^\}\n', '''loki.process "suricata" {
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
''', c, count=1, flags=re.S | re.M)
open(p, "w").write(c)
PY
pkill -x alloy 2>/dev/null; for i in $(seq 50); do pgrep -x alloy >/dev/null || break; sleep 0.2; done
nohup alloy run --server.http.listen-addr=127.0.0.1:12345 --storage.path=/var/lib/alloy --disable-reporting \
  /etc/alloy/config.alloy >/var/log/alloy.log 2>&1 &
sleep 5
