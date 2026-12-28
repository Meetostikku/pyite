#!/bin/bash
# mon: Copperleaf's monitoring server (pyite/host, docs/ITOPS_COMPONENTS.md). Prometheus scrapes the two customers'
# probes (ops-probe on cust1 and cust2); one alert rule, ShopDownFromCustomer, fires when a customer can't load the
# shop; Alertmanager sends it to pyite-pager, which pages the person on call through ntfy (the pager app) and
# escalates to jo when nobody acknowledges. Gatus is the public status page: its "customers" endpoints are fed
# from the customers' probes (status-feed), its announcements from the incident ticket (status-sync). The same
# alert path as the on-call module's (ops-oncall), without the rotation: you hold the pager in this series.
ip addr add 192.168.0.12/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
mkdir -p /etc/prometheus/rules /var/lib/prometheus /etc/alertmanager /var/lib/alertmanager /etc/pyite-pager \
  /etc/ntfy /var/lib/ntfy /etc/gatus /var/lib/gatus /var/lib/status

# Prometheus: the customers' probes, every 5 seconds (ops-probe itself probes every second)
cat > /etc/prometheus/prometheus.yml <<'YML'
global:
  scrape_interval: 5s
  evaluation_interval: 5s
alerting:
  alertmanagers:
    - static_configs: [{targets: ["127.0.0.1:9093"]}]
rule_files: ["/etc/prometheus/rules/*.yml"]
scrape_configs:
  - job_name: customer-probe
    static_configs:
      - targets: ["192.168.0.41:9115"]
        labels: {customer: cust1, isp: isp1}
      - targets: ["192.168.0.42:9115"]
        labels: {customer: cust2, isp: isp2}
YML
# One rule: the shop (web1 or web2, ops-probe's "any" target) fails from a customer for 20 seconds in a row. It is
# armed (moved into rules/) only once both customers have loaded the shop, so the lab's own start, while the routes
# still converge, pages nobody.
cat > /etc/prometheus/shop.yml.pending <<'YML'
groups:
  - name: shop
    rules:
      - alert: ShopDownFromCustomer
        expr: max_over_time(ops_probe_success{target="shop"}[20s]) == 0
        labels: {severity: critical, service: shop}
        annotations:
          summary: "The shop does not load from {{ $labels.customer }} (behind {{ $labels.isp }})"
          runbook: "netops/network runbooks/; incident form in ops/tracker"
YML
pgrep -x prometheus >/dev/null || nohup prometheus --config.file=/etc/prometheus/prometheus.yml \
  --storage.tsdb.path=/var/lib/prometheus --web.listen-address=0.0.0.0:9090 --web.enable-lifecycle \
  >/var/log/prometheus.log 2>&1 &
cat > /usr/local/bin/arm-alerts <<'SH'
#!/bin/bash
# arm-alerts: once both customers' shop probes succeed (up to 10 minutes), put the alert rule in place and reload
[ -f /etc/prometheus/rules/shop.yml ] && exit 0
for i in $(seq 200); do
  n=$(curl -s --max-time 5 --get --data-urlencode 'query=count(min_over_time(ops_probe_success{target="shop"}[15s]) == 1)' \
      http://127.0.0.1:9090/api/v1/query | jq -r '.data.result[0].value[1] // 0' 2>/dev/null)
  [ "$n" = 2 ] && break; sleep 3
done
mv /etc/prometheus/shop.yml.pending /etc/prometheus/rules/shop.yml
curl -s --max-time 10 --retry 3 -X POST http://127.0.0.1:9090/-/reload
echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) alerts armed (both customers load the shop: ${n:-0} of 2)" >> /var/log/arm-alerts.log
SH
chmod 755 /usr/local/bin/arm-alerts
[ -f /etc/prometheus/rules/shop.yml ] || setsid sh -c 'exec /usr/local/bin/arm-alerts' </dev/null >/dev/null 2>&1 &

# Alertmanager: every shop alert to the pager, as you (you hold the pager in this series). group_wait 10s: the
# first notification waits 10 seconds for other alerts of the same group.
cat > /etc/alertmanager/alertmanager.yml <<'YML'
route:
  receiver: pager
  group_by: [alertname, service]
  group_wait: 10s
  group_interval: 1m
  repeat_interval: 4h
receivers:
  - name: pager
    webhook_configs:
      - url: http://127.0.0.1:9095/alertmanager?to=you&source=alertmanager
        send_resolved: true
YML
pgrep -x alertmanager >/dev/null || nohup alertmanager --config.file=/etc/alertmanager/alertmanager.yml \
  --storage.path=/var/lib/alertmanager --web.listen-address=0.0.0.0:9093 --cluster.listen-address= \
  >/var/log/alertmanager.log 2>&1 &

# ntfy: the pager app's server (the image's offline config: no relay, no sign-up, the web app from the binary)
cp /etc/ntfy/server.yml.pyite /etc/ntfy/server.yml
sed -i 's#^base-url:.*#base-url: "http://192.168.0.12:2586"#' /etc/ntfy/server.yml
pgrep -x ntfy >/dev/null || setsid sh -c 'exec ntfy serve -c /etc/ntfy/server.yml >>/var/log/ntfy.out 2>&1' </dev/null >/dev/null 2>&1 &

# pyite-pager: you are paged first; unacknowledged after 5 minutes, jo; after 10, lee
cat > /etc/pyite-pager/pager.yaml <<'YML'
listen: 0.0.0.0:9095
public_url: http://192.168.0.12:9095
ntfy: http://127.0.0.1:2586
log: /var/log/pyite-pager.jsonl
timezone: UTC
people:
  you: {topic: page-you}
  jo:  {topic: page-jo}
  lee: {topic: page-lee}
rotation:
  cycle: {minutes: 60, people: [you], anchor: "00:00"}
escalation:
  - {after: 300, to: jo}
  - {after: 600, to: lee}
severity: {critical: 5, warning: 3, info: 2}
notify_resolved: true
YML
# last night's incident, as the pager logged it (05:46 UTC: 21:46 the evening before in Copperleaf's time)
if [ ! -s /var/log/pyite-pager.jsonl ]; then
  python3 - <<'PY'
import datetime as dt, json, zoneinfo
la = zoneinfo.ZoneInfo("America/Los_Angeles")
d = (dt.datetime.now(la) - dt.timedelta(days=1)).date()
base = dt.datetime(d.year, d.month, d.day, 21, 46, 2, tzinfo=la).astimezone(dt.timezone.utc)
z = lambda s: (base + dt.timedelta(seconds=s)).strftime("%Y-%m-%dT%H:%M:%S.000Z")
a = {"alertname": "ShopDownFromCustomer", "fingerprint": "5c1f0e9a3b7d2e61", "severity": "critical",
     "labels": {"alertname": "ShopDownFromCustomer", "customer": "cust1", "isp": "isp1", "service": "shop", "severity": "critical"},
     "summary": "The shop does not load from cust1 (behind isp1)", "startsAt": z(25)}
ev = [{"ts": z(35), "event": "page", "page": "P0001", "alerts": [a], "fingerprints": [a["fingerprint"]], "severity": "critical",
       "group_key": "{}:{alertname=\"ShopDownFromCustomer\", service=\"shop\"}", "receiver": "pager", "source": "alertmanager",
       "primary": "you", "dup_of": None},
      {"ts": z(35), "event": "send", "page": "P0001", "to": "you", "step": 0, "topic": "page-you", "ok": True, "error": None, "kind": "page"},
      {"ts": z(118), "event": "ack", "page": "P0001", "by": "you", "note": "on it", "via": "ntfy"},
      {"ts": z(600), "event": "resolve", "page": "P0001", "fingerprints": [a["fingerprint"]]}]
with open("/var/log/pyite-pager.jsonl", "w") as f:
    for e in ev:
        f.write(json.dumps(e) + "\n")
PY
fi
for i in $(seq 40); do curl -sf --max-time 20 --retry 3 http://127.0.0.1:2586/v1/health >/dev/null && break; sleep 0.5; done
pgrep -f 'pyite-pager serve' >/dev/null || setsid sh -c 'exec pyite-pager serve -c /etc/pyite-pager/pager.yaml >>/var/log/pyite-pager.log 2>&1' </dev/null >/dev/null 2>&1 &

# Gatus, the status page customers see, on port 8080. GATUS_CONFIG_PATH is a folder: Gatus merges every YAML file in
# it (lists are appended), so status-sync can own announcements.yaml alone. Gatus reloads a file that changes.
cat > /etc/gatus/config.yaml <<'YML'
skip-invalid-config-update: true   # a bad edit is skipped, not fatal (Gatus would exit)
web: {port: 8080}
storage: {type: sqlite, path: /var/lib/gatus/data.db}
ui: {title: "Copperleaf Outfitters status", header: "Copperleaf Outfitters", dashboard-heading: "Shop status"}
# The shop's status: web1 and web2, each checked every 10 seconds
endpoints:
  - {name: web1, group: shop, url: "http://192.168.0.31/healthz", interval: 10s, conditions: ["[STATUS] == 200"]}
  - {name: web2, group: shop, url: "http://192.168.0.32/healthz", interval: 10s, conditions: ["[STATUS] == 200"]}
YML
[ -f /etc/gatus/announcements.yaml ] || echo 'announcements: []' > /etc/gatus/announcements.yaml
pgrep -x gatus >/dev/null || GATUS_CONFIG_PATH=/etc/gatus setsid sh -c 'exec gatus >>/var/log/gatus.log 2>&1' </dev/null >/dev/null 2>&1 &

# status-feed: every 10 seconds, each customer's last 10 shop probes (ops-probe's metrics) -> Gatus, as a success when
# none of them failed
cat > /usr/local/bin/status-feed <<'PY'
#!/usr/bin/env python3
"""status-feed: the customers' view of the shop, pushed to the status page (Gatus external endpoints) every 10 s.
Reads each customer's ops-probe log over HTTP (its /metrics: probes and failures counters) and reports a success to
Gatus when no shop probe failed since the last push. Lab series inc-drill."""
import re, time, urllib.request
FEEDS = [("http://192.168.0.41:9115/metrics", "shop_customers-on-isp1", "lab-only-status-feed-1"),
         ("http://192.168.0.42:9115/metrics", "shop_customers-on-isp2", "lab-only-status-feed-2")]
last = {}
def counters(url):
    text = urllib.request.urlopen(url, timeout=3).read().decode()
    get = lambda m: float(re.search(r'^%s\{[^}]*target="shop"[^}]*\} (\S+)$' % m, text, re.M).group(1))
    return get("ops_probe_probes_total"), get("ops_probe_failures_total")
while True:
    for url, key, token in FEEDS:
        try:
            p, f = counters(url)
            p0, f0 = last.get(key, (p - 1, f))
            ok = (f - f0) == 0 and p > p0
            last[key] = (p, f)
            err = "" if ok else "the shop did not answer this customer"
        except Exception as e:  # the customer is unreachable: say so, don't guess
            ok, err = False, "no probe data"
        q = "success=%s&error=%s" % ("true" if ok else "false", urllib.request.quote(err))
        req = urllib.request.Request("http://127.0.0.1:8080/api/v1/endpoints/%s/external?%s" % (key, q), method="POST",
                                     headers={"Authorization": "Bearer " + token})
        try:
            urllib.request.urlopen(req, timeout=3).read()
        except Exception:
            pass
    time.sleep(10)
PY
chmod 755 /usr/local/bin/status-feed
pgrep -f /usr/local/bin/status-feed >/dev/null || setsid sh -c 'exec /usr/local/bin/status-feed >>/var/log/status-feed.log 2>&1' </dev/null >/dev/null 2>&1 &

# status-sync: the status page's announcements come from the incident ticket. A comment on an open or closed
# ops/tracker issue labeled incident that starts with /status <state>: <message for customers>
# becomes an announcement (its time is the comment's time); statuspage confirms it in the ticket. Only the newest
# announcement stays on the page; earlier ones move to "Past Announcements" (archived), so the history stays. On its
# first start it takes the updates already in the tickets as confirmed (statuspage confirmed them at the time).
cat > /usr/local/bin/status-sync <<'PY'
#!/usr/bin/env python3
"""status-sync: incident ticket comments '/status <state>: <message>' -> Gatus announcements (lab series inc-drill).
Reads every incident's comments every 3 seconds, writes the announcements file Gatus reads, and confirms each
update it shows in the ticket as statuspage."""
import json, os, re, time, urllib.request
API = "http://192.168.0.11:3000/api/v1"
TOKEN = open("/etc/status-sync.token").read().strip()
OUT = "/etc/gatus/announcements.yaml"
DONE = "/var/lib/status/done.json"
TYPES = {"investigating": "outage", "identified": "outage", "monitoring": "warning"}
RX = re.compile(r"^/status\s+(%s)\s*:\s*(.+)" % "|".join(TYPES), re.I | re.S)
def get(path):
    r = urllib.request.Request(API + path, headers={"Authorization": "token " + TOKEN})
    return json.load(urllib.request.urlopen(r, timeout=5))
def post(path, body):
    r = urllib.request.Request(API + path, data=json.dumps(body).encode(), method="POST",
                               headers={"Authorization": "token " + TOKEN, "Content-Type": "application/json"})
    urllib.request.urlopen(r, timeout=5).read()
done = set()
first = not os.path.exists(DONE)
try:
    done = set(json.load(open(DONE)))
except Exception:
    pass
last = None
while True:
    try:
        items = []
        for st in ("open", "closed"):
            for i in get("/repos/ops/tracker/issues?type=issues&labels=incident&state=%s&limit=50" % st):
                for c in get("/repos/ops/tracker/issues/%d/comments" % i["number"]):
                    m = RX.match(c["body"].strip())
                    if not m or c["user"]["login"] == "statuspage":
                        continue
                    state, msg = m.group(1).lower(), " ".join(m.group(2).split())
                    ts = c["created_at"].replace("+00:00", "Z")
                    items.append((c["created_at"], c["id"], i["number"], state, msg, ts))
        items.sort()
        if first:
            done.update(cid for _, cid, _, _, _, _ in items)
            json.dump(sorted(done), open(DONE, "w"))
            first = False
        ann = [{"timestamp": t, "type": TYPES[s], "message": "%s: %s" % (s.capitalize(), m), "archived": True}
               for _, _, _, s, m, t in items]
        if ann:
            ann[-1]["archived"] = False
        text = "announcements:\n" + "".join(
            "  - {timestamp: %s, type: %s, archived: %s, message: %s}\n"
            % (a["timestamp"], a["type"], "true" if a["archived"] else "false", json.dumps(a["message"])) for a in ann)
        if not ann:
            text = "announcements: []\n"
        if text != last:
            open(OUT, "w").write(text)
            last = text
        for _, cid, num, s, m, t in items:
            if cid not in done:
                post("/repos/ops/tracker/issues/%d/comments" % num,
                     {"body": "Status page updated (%s, shown as \"%s\"): %s: %s" % (t, TYPES[s], s.capitalize(), m)})
                done.add(cid)
                json.dump(sorted(done), open(DONE, "w"))
    except Exception as e:
        print(time.strftime("%H:%M:%S"), "status-sync:", e, flush=True)
    time.sleep(3)
PY
chmod 755 /usr/local/bin/status-sync
# its Gitea token: once Gitea is up, mon makes one for the account statuspage with its password (test values for
# this lab series only)
(
  for i in $(seq 240); do curl -sf --max-time 20 --retry 3 http://192.168.0.11:3000/api/healthz >/dev/null && break; sleep 1; done
  for i in $(seq 90); do
    t=$(curl -sS --max-time 20 --retry 3 -u statuspage:statuspage-lab-pw1 -H 'Content-Type: application/json' -X POST \
        http://192.168.0.11:3000/api/v1/users/statuspage/tokens \
        -d "{\"name\": \"status-sync-$(date +%s)\", \"scopes\": [\"write:issue\", \"read:repository\"]}" | jq -r '.sha1 // empty')
    [ -n "$t" ] && { umask 077; echo "$t" > /etc/status-sync.token; break; }
    sleep 2
  done
  # last night's tickets first: git.sh opens this morning's ticket #7 once the tracker's history is in place
  for i in $(seq 450); do
    [ "$(curl -s --max-time 10 -o /dev/null -w '%{http_code}' -H "Authorization: token $(cat /etc/status-sync.token 2>/dev/null)" \
         http://192.168.0.11:3000/api/v1/repos/ops/tracker/issues/7)" = 200 ] && break
    sleep 2
  done
  pgrep -f /usr/local/bin/status-sync >/dev/null || setsid sh -c 'exec /usr/local/bin/status-sync >>/var/log/status-sync.log 2>&1' </dev/null >/dev/null 2>&1 &
) >/var/log/mon-setup.log 2>&1 &

# prom QUERY: ask Prometheus and print each answer as "labels  value"
cat > /usr/local/bin/prom <<'SH'
#!/bin/sh
curl -s --max-time 20 --retry 3 --get --data-urlencode "query=$1" http://127.0.0.1:9090/api/v1/query \
  | jq -r 'if .status != "success" then "error: \(.error)" else .data.result[]? | "\(.metric | to_entries | map("\(.key)=\(.value)") | join(" "))  \(.value[1])" end'
SH
chmod 755 /usr/local/bin/prom
true
