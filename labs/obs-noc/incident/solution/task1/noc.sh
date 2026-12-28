# Task 1: start the drill, then wait for the page (up to 110 s)
drill start
for i in $(seq 55); do grep -q '"status": "firing", "alertname": "SLOFastBurn"' /var/log/pager.jsonl 2>/dev/null && break; sleep 2; done
grep '"alertname": "SLOFastBurn"' /var/log/pager.jsonl | tail -n 1 | cut -c1-160
