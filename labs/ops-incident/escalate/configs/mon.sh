#!/bin/bash
# mon: Copperleaf's monitoring server (pyite/host, docs/ITOPS_COMPONENTS.md). Prometheus scrapes the two customers'
# probes (ops-probe on cust1 and cust2); one alert rule, ShopDownFromCustomer, fires when a customer can't load the
# shop; Alertmanager sends it to pyite-pager, which pages the person on call through ntfy (the pager app) and
# escalates to jo when nobody acknowledges. Gatus is the public status page: its "customers" endpoints are fed
# from the customers' probes (status-feed), its announcements from the incident ticket (status-sync). The same
# alert path as the on-call module's (ops-oncall), without the rotation: you hold the pager in this lab.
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

# Alertmanager: every shop alert to the pager, as you (you hold the pager in this lab). group_wait 10s: the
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

# pyite-pager: you are paged first; unacknowledged after 5 minutes, jo; after 10, lee. dana (head of
# infrastructure) can be paged too, but she is in neither the rotation nor the escalation: only a page sent to her
# by name reaches her (inc page dana on ctl, which sends the pager an Alertmanager-style page with ?to=dana)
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
  dana: {topic: page-dana}
rotation:
  cycle: {minutes: 60, people: [you], anchor: "00:00"}
escalation:
  - {after: 300, to: jo}
  - {after: 600, to: lee}
severity: {critical: 5, warning: 3, info: 2}
notify_resolved: true
YML
for i in $(seq 40); do curl -sf --max-time 20 --retry 3 http://127.0.0.1:2586/v1/health >/dev/null && break; sleep 0.5; done
pgrep -f 'pyite-pager serve' >/dev/null || setsid sh -c 'exec pyite-pager serve -c /etc/pyite-pager/pager.yaml >>/var/log/pyite-pager.log 2>&1' </dev/null >/dev/null 2>&1 &

# Gatus, the status page customers see, on port 8080. GATUS_CONFIG_PATH is a folder: Gatus merges every YAML file in
# it (lists are appended), so status-sync can own announcements.yaml alone. Gatus reloads a file that changes.
cat > /etc/gatus/config.yaml <<'YML'
skip-invalid-config-update: true   # a bad edit is skipped, not fatal (Gatus would exit)
web: {port: 8080}
storage: {type: sqlite, path: /var/lib/gatus/data.db}
ui: {title: "Copperleaf Outfitters status", header: "Copperleaf Outfitters", dashboard-heading: "Shop status"}
# What customers on each Internet provider see: pushed in every 10 seconds by status-feed from the customers' own
# probes (cust1 behind isp1, cust2 behind isp2), so the page shows the shop from outside, as a customer meets it.
external-endpoints:
  - {name: "customers on isp1", group: shop, token: "lab-only-status-feed-1"}
  - {name: "customers on isp2", group: shop, token: "lab-only-status-feed-2"}
# The web servers themselves, checked by Gatus from inside the network every 10 seconds, in a group of their own
# (Gatus starts only with at least one endpoint it checks itself)
endpoints:
  - {name: web1, group: servers, url: "http://192.168.0.31/healthz", interval: 10s, conditions: ["[STATUS] == 200"]}
  - {name: web2, group: servers, url: "http://192.168.0.32/healthz", interval: 10s, conditions: ["[STATUS] == 200"]}
YML
[ -f /etc/gatus/announcements.yaml ] || echo 'announcements: []' > /etc/gatus/announcements.yaml
pgrep -x gatus >/dev/null || GATUS_CONFIG_PATH=/etc/gatus setsid sh -c 'exec gatus >>/var/log/gatus.log 2>&1' </dev/null >/dev/null 2>&1 &

# status-feed: every 10 seconds, each customer's last 10 shop probes (ops-probe's metrics) -> Gatus, as a success when
# none of them failed
cat > /usr/local/bin/status-feed <<'PY'
#!/usr/bin/env python3
"""status-feed: the customers' view of the shop, pushed to the status page (Gatus external endpoints) every 10 s.
Reads each customer's ops-probe log over HTTP (its /metrics: probes and failures counters) and reports a success to
Gatus when no shop probe failed since the last push. Lab inc-escalate."""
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
# ops/tracker issue labeled incident that starts with
#     /status investigating|identified|monitoring|resolved: <message for customers>
# becomes an announcement (its time is the comment's time); statuspage confirms it in the ticket. Only the newest
# announcement stays on the page; earlier ones move to "Past Announcements" (archived), so the history stays.
cat > /usr/local/bin/status-sync <<'PY'
#!/usr/bin/env python3
"""status-sync: incident ticket comments '/status <state>: <message>' -> Gatus announcements (lab inc-escalate).
State -> Gatus type: investigating, identified -> outage; monitoring -> warning; resolved -> operational."""
import json, re, time, urllib.request
API = "http://192.168.0.11:3000/api/v1"
TOKEN = open("/etc/status-sync.token").read().strip()
OUT = "/etc/gatus/announcements.yaml"
TYPES = {"investigating": "outage", "identified": "outage", "monitoring": "warning", "resolved": "operational"}
RX = re.compile(r"^/status\s+(investigating|identified|monitoring|resolved)\s*:\s*(.+)", re.I | re.S)
def get(path):
    r = urllib.request.Request(API + path, headers={"Authorization": "token " + TOKEN})
    return json.load(urllib.request.urlopen(r, timeout=5))
def post(path, body):
    r = urllib.request.Request(API + path, data=json.dumps(body).encode(), method="POST",
                               headers={"Authorization": "token " + TOKEN, "Content-Type": "application/json"})
    urllib.request.urlopen(r, timeout=5).read()
done = set()
try:
    done = set(json.load(open("/var/lib/status/done.json")))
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
                json.dump(sorted(done), open("/var/lib/status/done.json", "w"))
    except Exception as e:
        print(time.strftime("%H:%M:%S"), "status-sync:", e, flush=True)
    time.sleep(3)
PY
chmod 755 /usr/local/bin/status-sync
# its Gitea token: once Gitea is up, mon makes one for the account statuspage with its password (test values for
# this lab only)
(
  for i in $(seq 240); do curl -sf --max-time 20 --retry 3 http://192.168.0.11:3000/api/healthz >/dev/null && break; sleep 1; done
  for i in $(seq 90); do
    t=$(curl -sS --max-time 20 --retry 3 -u statuspage:statuspage-lab-pw1 -H 'Content-Type: application/json' -X POST \
        http://192.168.0.11:3000/api/v1/users/statuspage/tokens \
        -d "{\"name\": \"status-sync-$(date +%s)\", \"scopes\": [\"write:issue\", \"read:repository\"]}" | jq -r '.sha1 // empty')
    [ -n "$t" ] && { umask 077; echo "$t" > /etc/status-sync.token; break; }
    sleep 2
  done
  pgrep -f /usr/local/bin/status-sync >/dev/null || setsid sh -c 'exec /usr/local/bin/status-sync >>/var/log/status-sync.log 2>&1' </dev/null >/dev/null 2>&1 &
) >/var/log/mon-setup.log 2>&1 &

# dana-phone: dana's pager app, played by a script (lab inc-escalate). Every 3 seconds it reads the pager's pages:
# a page sent to dana that nobody has acknowledged, dana acknowledges (as dana) and joins the open incident ticket
# in ops/tracker as @dana. Later she relays what isp2's NOC tells her: once when they confirm a fault on their side,
# and once when cust2 (isp2's customer) has answered every probe for a minute after failing. What she says is
# fixed text; when she says it comes from the pager and the probes. Her Gitea token: made below, with her test password.
cat > /usr/local/bin/dana-phone <<'PY'
#!/usr/bin/env python3
"""dana-phone: dana's answers to her pages (lab inc-escalate). State in /var/lib/dana/state.json."""
import json, time, urllib.parse, urllib.request
PAGER = "http://127.0.0.1:9095/api"
API = "http://192.168.0.11:3000/api/v1/repos/ops/tracker"
PROM = "http://127.0.0.1:9090/api/v1/query"
TOKEN = open("/etc/dana.token").read().strip()
ST = "/var/lib/dana/state.json"
def req(url, body=None, token=None):
    h = {"Content-Type": "application/json"}
    if token:
        h["Authorization"] = "token " + token
    r = urllib.request.Request(url, data=json.dumps(body).encode() if body is not None else None, headers=h,
                               method="POST" if body is not None else "GET")
    return json.load(urllib.request.urlopen(r, timeout=10))
def prom(q):
    r = req(PROM + "?" + urllib.parse.urlencode({"query": q}))["data"]["result"]
    return float(r[0]["value"][1]) if r else None
def incident():
    items = req(API + "/issues?type=issues&labels=incident&state=open&limit=10", token=TOKEN)
    items = [i for i in items if i["title"].upper().startswith("INC")]
    return max(items, key=lambda i: i["number"])["number"] if items else None
def say(n, text):
    req(API + "/issues/%d/comments" % n, {"body": text}, TOKEN)
try:
    st = json.load(open(ST))
except Exception:
    st = {}
while True:
    try:
        for p in req(PAGER + "/pages"):
            if p.get("primary") != "dana" or p.get("acked_at") or p["id"] in st.get("acked", []):
                continue
            time.sleep(4)
            req(PAGER + "/pages/%s/ack" % p["id"], {"by": "dana", "note": "on it: calling the provider"})
            st.setdefault("acked", []).append(p["id"])
            n = incident()
            if n:
                summary = " ".join(a.get("summary", "") for a in p.get("alerts", []))
                say(n, "dana here: I have your page (%s, \"%s\"). I'm calling isp2's NOC (+1 555 0102, netops/docs Contacts) "
                       "and going over their heads if I must; I'll post what they say here. You stay commander. I'll also tell "
                       "the business this is a SEV-1." % (p["id"], summary[:120]))
                st.update(joined=time.time(), incident=n)
        n = st.get("incident")
        if n and not st.get("noc") and time.time() - st["joined"] > 40:
            say(n, "dana: isp2's NOC confirms a fault inside their own network. They are working on it and give no time yet. "
                   "Nothing for us to change on our side for their part; plan as if it lasts.")
            st["noc"] = time.time()
        if n and st.get("noc") and not st.get("fixed") and time.time() - st["noc"] > 60:
            bad = prom('min_over_time(ops_probe_success{target="shop",customer="cust2"}[10m])')
            good = prom('min_over_time(ops_probe_success{target="shop",customer="cust2"}[60s])')
            if bad == 0 and good == 1:
                say(n, "dana: isp2's NOC says their fault is fixed. cust2, their customer, has loaded the shop at every probe for a "
                       "minute now. Whether that's long enough to call it over is your call (the exit criteria).")
                st["fixed"] = time.time()
        json.dump(st, open(ST, "w"))
    except Exception as e:
        print(time.strftime("%H:%M:%S"), "dana-phone:", e, flush=True)
    time.sleep(3)
PY
chmod 755 /usr/local/bin/dana-phone
mkdir -p /var/lib/dana
(
  for i in $(seq 240); do curl -sf --max-time 20 --retry 3 http://192.168.0.11:3000/api/healthz >/dev/null && break; sleep 1; done
  for i in $(seq 90); do
    t=$(curl -sS --max-time 20 --retry 3 -u dana:dana-lab-pw1 -H 'Content-Type: application/json' -X POST \
        http://192.168.0.11:3000/api/v1/users/dana/tokens \
        -d "{\"name\": \"dana-phone-$(date +%s)\", \"scopes\": [\"write:issue\", \"read:repository\"]}" | jq -r '.sha1 // empty')
    [ -n "$t" ] && { umask 077; echo "$t" > /etc/dana.token; break; }
    sleep 2
  done
  pgrep -f /usr/local/bin/dana-phone >/dev/null || setsid sh -c 'exec /usr/local/bin/dana-phone >>/var/log/dana-phone.log 2>&1' </dev/null >/dev/null 2>&1 &
) >/var/log/dana-setup.log 2>&1 &

# prom QUERY: ask Prometheus and print each answer as "labels  value"
cat > /usr/local/bin/prom <<'SH'
#!/bin/sh
curl -s --max-time 20 --retry 3 --get --data-urlencode "query=$1" http://127.0.0.1:9090/api/v1/query \
  | jq -r 'if .status != "success" then "error: \(.error)" else .data.result[]? | "\(.metric | to_entries | map("\(.key)=\(.value)") | join(" "))  \(.value[1])" end'
SH
chmod 755 /usr/local/bin/prom
true
