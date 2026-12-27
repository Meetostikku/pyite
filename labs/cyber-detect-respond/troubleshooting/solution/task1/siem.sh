# Task 1 (siem): the suricata job reads the time the IDS wrote with its offset from UTC, as the firewall job
# does: the json stage takes the whole timestamp field, and the format includes the offset (-0700).
python3 - <<'PY'
import yaml
p = "/etc/promtail/promtail.yaml"
c = yaml.safe_load(open(p))
for j in c["scrape_configs"]:
    if j["job_name"] == "suricata":
        j["pipeline_stages"] = [
            {"json": {"expressions": {"time": "timestamp", "src_ip": "src_ip"}}},
            {"timestamp": {"source": "time", "format": "2006-01-02T15:04:05.999999-0700"}},
            {"labels": {"src_ip": None}},
        ]
yaml.safe_dump(c, open(p, "w"), sort_keys=False)
PY
pkill -x promtail 2>/dev/null; for i in $(seq 50); do pgrep -x promtail >/dev/null || break; sleep 0.2; done
nohup promtail -config.file=/etc/promtail/promtail.yaml >/var/log/promtail.log 2>&1 &
sleep 5
