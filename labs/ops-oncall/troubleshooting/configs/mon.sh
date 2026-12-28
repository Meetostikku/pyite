#!/bin/sh
# mon: Copperleaf's monitoring server on the ops LAN (192.168.0.12), and your terminal for oncall-troubleshooting.
#   Prometheus     scrapes ops-probe on cust1/cust2 and oncall-node on the routers and web servers; the rules in
#                  /etc/prometheus/rules/copperleaf.yml
#   Alertmanager   /etc/alertmanager/alertmanager.yml: who is told, and how (the team's routing, on real hours)
#   pyite-pager    turns a notification into a page, escalates, takes acknowledgments (/var/log/pyite-pager.jsonl)
#   ntfy           where the pages land (http://mon:2586/page-you, page-jo, page-lee)
#   oncall-ticket  Alertmanager's ticket receiver (an issue in netops/ops) and log receiver, port 9097
#   oncall-alerts, oncall-routes-test, oncall-tshoot-check   configuration switch, routing tests, the lab's checks
# No lab clock here: this lab's rotation is in real clock time (the oncall-shift series compresses it). The lab's
# files are in /etc/oncall/files; your working copies in /root/oncall. Programs run in the background
# (busybox setsid, then &) and log in UTC.
ip addr add 192.168.0.12/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip route del default dev eth0 2>/dev/null
# The lab's files, as the team left them (read them here or in /etc/oncall/files on mon)
mkdir -p /etc/oncall/files
cat > /etc/oncall/files/prometheus.yml <<'EOF_PROMETHEUS_YML'
# mon's Prometheus: what the on-call team's alerts are computed from. Every target is on the ops LAN.
global: {scrape_interval: 2s, evaluation_interval: 2s}
rule_files: [/etc/prometheus/rules/*.yml]
alerting:
  alertmanagers: [{static_configs: [{targets: ["127.0.0.1:9093"]}]}]
scrape_configs:
  - job_name: customers          # ops-probe on cust1 and cust2: the shop as a customer sees it
    static_configs:
      - {targets: ["192.168.0.41:9115"], labels: {customer: cust1}}
      - {targets: ["192.168.0.42:9115"], labels: {customer: cust2}}
  - job_name: nodes              # oncall-node on the routers and the web servers: links, BGP, disk, nginx
    static_configs:
      - {targets: ["192.168.0.1:9310"], labels: {node: edge1}}
      - {targets: ["192.168.0.2:9310"], labels: {node: edge2}}
      - {targets: ["192.168.0.3:9310"], labels: {node: core1}}
      - {targets: ["192.168.0.4:9310"], labels: {node: core2}}
      - {targets: ["192.168.0.31:9310"], labels: {node: web1}}
      - {targets: ["192.168.0.32:9310"], labels: {node: web2}}
EOF_PROMETHEUS_YML
chmod 644 /etc/oncall/files/prometheus.yml
cat > /etc/oncall/files/rules.yml <<'EOF_RULES_YML'
# Copperleaf's alert rules, as the Observability team wrote them (auto-observability-alerts teaches how). Each
# carries a severity, which says how urgent it is, and a service, which says what it belongs to. Who gets told,
# and how, is Alertmanager's business: /etc/alertmanager/alertmanager.yml.
groups:
  - name: shop
    rules:
      - alert: ShopDownFromCustomer      # neither web1 nor web2 answers a customer: the shop is down for them
        expr: ops_probe_success{target="shop"} == 0
        for: 30s
        labels: {severity: critical, service: shop}
        annotations: {summary: "The shop does not answer from {{ $labels.customer }}"}
      - alert: WebDown                   # one web server does not answer a customer
        expr: ops_probe_success{target=~"web1|web2"} == 0
        for: 30s
        labels: {severity: critical, service: shop}
        annotations: {summary: "{{ $labels.target }} does not answer from {{ $labels.customer }}"}
      - alert: DiskFilling               # the shop's log filesystem is filling up: someone has to clean it this week
        expr: oncall_disk_used_ratio > 0.85
        for: 30s
        labels: {severity: warning, service: shop}
        annotations: {summary: "{{ $labels.node }}: {{ $labels.mount }} is {{ $value | humanizePercentage }} full"}
  - name: network
    rules:
      - alert: BGPPeerDown               # one ISP session down: the other ISP still carries the shop
        expr: oncall_bgp_peer_up == 0
        for: 0s
        labels: {severity: warning, service: network}
        annotations: {summary: "{{ $labels.node }}: BGP session to {{ $labels.description }} ({{ $labels.peer }}) is down"}
      - alert: LinkDown                  # a core link down: OSPF routes around it
        expr: oncall_link_up == 0
        for: 0s
        labels: {severity: info, service: network}
        annotations: {summary: "{{ $labels.node }}: {{ $labels.iface }} is down"}
EOF_RULES_YML
chmod 644 /etc/oncall/files/rules.yml
cat > /etc/oncall/files/alertmanager-found.yml <<'EOF_ALERTMANAGER_FOUND_YML'
# Copperleaf's Alertmanager configuration, as the on-call team keeps it. This week you are on call around the
# clock; on her shift at the Denver office, jo is paged with you.
route:
  receiver: log                 # anything no route below takes: logged, never a page
  group_by: [alertname, service]
  group_wait: 10s
  group_interval: 1m
  repeat_interval: 1h
  routes:
    # web servers: jo moved the shop to web1 and web2 in November
    - matchers: ['alertname="WebDown"']
      receiver: pager-jo
    # critical: the person on call, all week
    - matchers: ['severity="critical"']
      receiver: pager-you
      continue: true
    # critical on jo's shift: jo too, she is in the office and can start at once
    - matchers: ['severity="critical"']
      receiver: pager-jo
      active_time_intervals: [jo-days]
    - matchers: ['severity="warning"']
      receiver: ticket
    - matchers: ['severity="info"']
      receiver: log
inhibit_rules:
  # while customers can't reach the shop at all, the per-server WebDown alerts say nothing new
  - source_matchers: ['alertname="ShopDownFromCustomer"']
    target_matchers: ['alertname="WebDown"']
    equal: [service]
time_intervals:
  # jo's shift this week: @@JO_SHIFT@@ at the Denver office, every day
  - name: jo-days
    time_intervals:
      - times:
@@JO_TIMES@@
receivers:
  - name: pager-you
    webhook_configs: [{url: "http://127.0.0.1:9095/alertmanager?to=you", send_resolved: true}]
  - name: pager-jo
    webhook_configs: [{url: "http://127.0.0.1:9095/alertmanager?to=jo", send_resolved: true}]
  - name: ticket
    webhook_configs: [{url: "http://127.0.0.1:9097/ticket", send_resolved: true}]
  - name: log
    webhook_configs: [{url: "http://127.0.0.1:9097/log", send_resolved: true}]
EOF_ALERTMANAGER_FOUND_YML
# jo's shift (#1746): set once, when the lab first boots, to start at the next full hour in Denver plus 4 hours
# and run 10 hours, and written into the team's file as its jo-days time interval.
mkdir -p /var/lib/oncall
python3 - /var/lib/oncall/jo-shift.json /etc/oncall/files/alertmanager-found.yml <<'EOF_JO_SHIFT'
import json, os, sys
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo
state, am = sys.argv[1], sys.argv[2]
if not os.path.exists(state):
    now = datetime.now(ZoneInfo("America/Denver"))
    start = (now.hour + 1 + 4) % 24
    json.dump({"start": start, "hours": 10, "shift": f"{start:02d}:00 to {(start + 10) % 24:02d}:00",
               "set": now.isoformat(timespec="seconds")}, open(state, "w"))
    open(state, "a").write("\n")
c = json.load(open(state))
a, b = c["start"], c["start"] + c["hours"]
ranges = [(a, b)] if b <= 24 else [(a, 24), (0, b - 24)]
times = "\n".join(f"          - {{start_time: '{x:02d}:00', end_time: '{y:02d}:00'}}" for x, y in ranges)
text = open(am).read().replace("@@JO_TIMES@@", times).replace("@@JO_SHIFT@@", f"{a:02d}:00 to {b % 24:02d}:00")
open(am, "w").write(text)
EOF_JO_SHIFT
chmod 644 /etc/oncall/files/alertmanager-found.yml
cat > /etc/oncall/files/pager.yaml <<'EOF_PAGER_YAML'
# pyite-pager (docs/ITOPS_COMPONENTS.md §2). Alertmanager says who is primary (?to=you or ?to=jo); a page nobody
# acknowledges goes through the escalation steps below, each after its number of seconds. A step whose person
# already has the page is skipped.
listen: 0.0.0.0:9095
public_url: http://192.168.0.12:9095
ntfy: http://127.0.0.1:2586
log: /var/log/pyite-pager.jsonl
timezone: America/Denver
people:
  you: {topic: page-you}
  jo:  {topic: page-jo}
  lee: {topic: page-lee}
  sam: {topic: page-sam}
rotation:
  cycle: {minutes: 1440, people: [you], anchor: "00:00"}
escalation:
  - {after: 60, to: sam}
  - {after: 120, to: lee}
severity: {critical: 5, warning: 3, info: 2}
notify_resolved: true
EOF_PAGER_YAML
chmod 644 /etc/oncall/files/pager.yaml
cat > /etc/oncall/files/oncall-alerts <<'EOF_ONCALL_ALERTS'
#!/bin/sh
# oncall-alerts: put an alerting configuration in use on mon (ops-oncall, oncall-troubleshooting).
#
#   oncall-alerts use found   the team's configuration as you found it (/etc/oncall/files: alertmanager-found.yml,
#                             rules.yml, pager.yaml)
#   oncall-alerts use yours   your copy in /root/oncall: alertmanager.yml, rules.yml, pager.yaml
#   oncall-alerts which       which one is in use
#
# It checks the files first (amtool check-config, promtool check rules, pyite-pager check) and changes nothing if
# one fails. Then it copies them into place, reloads Alertmanager and Prometheus and restarts the pager (which
# rebuilds its pages from its log).
set -e
case "$1 $2" in
  "use found") src=/etc/oncall/files; am=$src/alertmanager-found.yml ;;
  "use yours") src=/root/oncall; am=$src/alertmanager.yml ;;
  "which "*) cat /var/lib/oncall/alerts-in-use 2>/dev/null || echo found; exit 0 ;;
  *) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
tmp=$(mktemp -d)
cp "$am" $tmp/alertmanager.yml
cp "$src/rules.yml" $tmp/rules.yml
cp "$src/pager.yaml" $tmp/pager.yaml
amtool check-config $tmp/alertmanager.yml >$tmp/am.out 2>&1 || { cat $tmp/am.out; echo "oncall-alerts: Alertmanager's file has an error: nothing changed" >&2; exit 1; }
promtool check rules $tmp/rules.yml >$tmp/rules.out 2>&1 || { cat $tmp/rules.out; echo "oncall-alerts: the rules have an error: nothing changed" >&2; exit 1; }
pyite-pager check -c $tmp/pager.yaml >$tmp/pager.out 2>&1 || { cat $tmp/pager.out; echo "oncall-alerts: the pager's file has an error: nothing changed" >&2; exit 1; }
cp $tmp/alertmanager.yml /etc/alertmanager/alertmanager.yml
cp $tmp/rules.yml /etc/prometheus/rules/copperleaf.yml
cp $tmp/pager.yaml /etc/pyite-pager/pager.yaml
rm -rf $tmp
curl --max-time 20 --retry 3 -sf -X POST http://127.0.0.1:9093/-/reload >/dev/null
curl --max-time 20 --retry 3 -sf -X POST http://127.0.0.1:9090/-/reload >/dev/null
pkill -f 'pyite-pager serve' 2>/dev/null || true
for i in $(seq 20); do pgrep -f 'pyite-pager serve' >/dev/null || break; sleep 0.2; done
setsid sh -c 'exec pyite-pager serve -c /etc/pyite-pager/pager.yaml >>/var/log/pyite-pager.log 2>&1' </dev/null >/dev/null 2>&1 &
for i in $(seq 50); do curl --max-time 20 --retry 3 -sf http://127.0.0.1:9095/healthz >/dev/null && break; sleep 0.2; done
mkdir -p /var/lib/oncall && echo "$2" > /var/lib/oncall/alerts-in-use
echo "in use: $2 (Alertmanager and Prometheus reloaded, the pager restarted)"
EOF_ONCALL_ALERTS
chmod 755 /etc/oncall/files/oncall-alerts
cat > /etc/oncall/files/oncall-ticket <<'EOF_ONCALL_TICKET'
#!/usr/bin/env python3
"""oncall-ticket: Alertmanager's ticket and log receivers (ops-oncall), on mon, port 9097. Standard library only.

  POST /ticket   Alertmanager's webhook: each firing alert becomes an issue in netops/ops on git, labeled alert,
                 titled "[alert] <alertname>: <summary>"; while that issue is open, the same alert firing again
                 adds a comment instead of a second issue; a resolved alert adds a "resolved" comment (the
                 issue stays open: a person closes it when the cause is fixed)
  POST /log      Alertmanager's webhook: each alert, one JSON line in /var/log/oncall-alerts.jsonl, nothing else
  POST /resolved Alertmanager's webhook from a route with no time interval: passes only the alerts that are
                 resolved on to the pager (firing ones are dropped: the person's own route pages for them). A
                 route outside its active_time_intervals sends nothing, so without this a page from the last
                 shift would never hear that its alert ended and would stay open in the pager.

Both also log every notification they got to /var/log/oncall-ticket.jsonl. Gitea is reached as the user
alertmanager (a test account for this lab only).
"""
import base64
import http.server
import json
import time
import urllib.parse
import urllib.request

GITEA = "http://192.168.0.11:3000/api/v1"
REPO = "netops/ops"
AUTH = "Basic " + base64.b64encode(b"alertmanager:alertmanager-lab-pw1").decode()   # lab-only test credential


def now():
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def jlog(path, d):
    with open(path, "a") as f:
        f.write(json.dumps({"ts": now(), **d}) + "\n")


def api(method, path, body=None):
    req = urllib.request.Request(GITEA + path, method=method, data=json.dumps(body).encode() if body is not None else None,
                                 headers={"Authorization": AUTH, "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=15) as r:
        return json.loads(r.read().decode() or "null")


def label_id(name):
    for l in api("GET", f"/repos/{REPO}/labels?limit=50"):
        if l["name"] == name:
            return l["id"]
    return None


def title(a):
    lb, an = a.get("labels", {}), a.get("annotations", {})
    return f"[alert] {lb.get('alertname')}: {an.get('summary') or ', '.join(f'{k}={v}' for k, v in sorted(lb.items()))}"


def ticket(alert):
    t = title(alert)
    q = urllib.parse.urlencode({"state": "open", "type": "issues", "labels": "alert", "q": t, "limit": 50})
    open_ = [i for i in api("GET", f"/repos/{REPO}/issues?{q}") if i["title"] == t]
    lb = alert.get("labels", {})
    detail = "\n".join(f"- {k}: `{v}`" for k, v in sorted(lb.items()))
    if alert.get("status") == "resolved":
        for i in open_:
            api("POST", f"/repos/{REPO}/issues/{i['number']}/comments", {"body": f"Resolved at {alert.get('endsAt')} (Alertmanager)."})
        return {"resolved": [i["number"] for i in open_]}
    if open_:
        i = open_[0]
        api("POST", f"/repos/{REPO}/issues/{i['number']}/comments", {"body": f"Firing again (since {alert.get('startsAt')})."})
        return {"comment": i["number"]}
    lid = label_id("alert")
    i = api("POST", f"/repos/{REPO}/issues", {"title": t, "labels": [lid] if lid else [],
            "body": f"Opened by Alertmanager's ticket receiver: this alert needs someone in working hours, not a page.\n\n"
                    f"Firing since {alert.get('startsAt')}.\n\n{detail}\n"})
    return {"opened": i["number"]}


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def reply(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        try:
            body = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)) or b"{}")
        except ValueError:
            return self.reply(400, {"error": "not JSON"})
        alerts = body.get("alerts") or []
        path = urllib.parse.urlparse(self.path).path
        jlog("/var/log/oncall-ticket.jsonl", {"path": path, "receiver": body.get("receiver"), "status": body.get("status"),
                                              "alerts": [a.get("labels", {}).get("alertname") for a in alerts]})
        if path == "/log":
            for a in alerts:
                jlog("/var/log/oncall-alerts.jsonl", {"status": a.get("status"), "labels": a.get("labels"),
                                                     "summary": a.get("annotations", {}).get("summary")})
            return self.reply(200, {"logged": len(alerts)})
        if path == "/resolved":
            ended = [a for a in alerts if a.get("status") == "resolved"]
            if not ended:
                return self.reply(200, {"passed": 0})
            req = urllib.request.Request("http://127.0.0.1:9095/alertmanager?source=resolver", method="POST",
                                         data=json.dumps({**body, "status": "resolved", "alerts": ended}).encode(),
                                         headers={"Content-Type": "application/json"})
            try:
                urllib.request.urlopen(req, timeout=5).read()
            except OSError as e:   # the pager restarting, say: Alertmanager will send it again
                return self.reply(503, {"error": str(e)[:300]})
            return self.reply(200, {"passed": len(ended)})
        if path != "/ticket":
            return self.reply(404, {"error": "POST /ticket, /log or /resolved"})
        done = []
        for a in alerts:
            try:
                done.append(ticket(a))
            except Exception as e:   # Gitea not up yet, say: Alertmanager will send it again
                jlog("/var/log/oncall-ticket.jsonl", {"error": str(e)[:300]})
                return self.reply(503, {"error": str(e)[:300]})
        self.reply(200, {"done": done})


http.server.ThreadingHTTPServer(("0.0.0.0", 9097), Handler).serve_forever()
EOF_ONCALL_TICKET
chmod 755 /etc/oncall/files/oncall-ticket
cat > /etc/oncall/files/oncall-routes-test <<'EOF_ONCALL_ROUTES_TEST'
#!/bin/sh
# oncall-routes-test FILE [CONFIG]: run every line of a routing test file through amtool (ops-oncall).
# A line is the receivers you expect (comma-separated, in order), then the alert's labels:
#     pager-you,pager-jo  alertname=ShopDownFromCustomer severity=critical service=shop
# Lines starting with # and empty lines are skipped. CONFIG defaults to the configuration in use.
f=${1:?usage: oncall-routes-test FILE [CONFIG]}
cfg=${2:-/etc/alertmanager/alertmanager.yml}
pass=0; fail=0
while read -r want labels; do
  case "$want" in ''|'#'*) continue ;; esac
  # shellcheck disable=SC2086
  got=$(amtool config routes test --config.file="$cfg" $labels 2>/dev/null)   # not its --alertmanager.url warning (#1604)
  if amtool config routes test --config.file="$cfg" --verify.receivers="$want" $labels >/dev/null 2>&1; then
    echo "PASS  $want  <=  $labels"; pass=$((pass + 1))
  else
    echo "FAIL  want $want, got $got  <=  $labels"; fail=$((fail + 1))
  fi
done < "$f"
echo "$pass passed, $fail failed"
[ "$fail" = 0 ] && [ "$pass" -gt 0 ]
EOF_ONCALL_ROUTES_TEST
chmod 755 /etc/oncall/files/oncall-routes-test
cat > /etc/oncall/files/oncall-tshoot-check <<'EOF_ONCALL_TSHOOT_CHECK'
#!/usr/bin/env python3
"""oncall-tshoot-check: the oncall-troubleshooting checks, run on mon (ops-oncall). Each prints "correct: ..." or
"not yet: ...". They read the configuration in use (/etc/alertmanager/alertmanager.yml, /etc/pyite-pager/pager.yaml)
with PyYAML, amtool and pyite-pager check, never the wall clock, so they give the same answer at any hour.

  ticket1   jo's working-hours route is active on her shift at the Denver office (/var/lib/oncall/jo-shift.json,
            set when the lab first booted), and at no other time, in winter and in summer (checked every 30
            minutes over a week in January and in July)
  ticket2   a WebDown alert reaches the same receivers as ShopDownFromCustomer, you among them
  ticket3   a page nobody acknowledges goes on to jo after 60 s and to lee after 120 s, and to nobody else
            (the pager's file in use, /etc/pyite-pager/pager.yaml)
"""
import json
import os
import subprocess
import sys
from datetime import datetime, timedelta, timezone

import yaml   # PyYAML is in pyite/host

try:
    from zoneinfo import ZoneInfo
except ImportError:   # Python < 3.9
    ZoneInfo = None

AM = "/etc/alertmanager/alertmanager.yml"
OFFICE = "America/Denver"
SHIFT = "/var/lib/oncall/jo-shift.json"   # jo's shift: {"start": hour in Denver, "hours": N}, written by mon.sh
SHOP = ["alertname=ShopDownFromCustomer", "severity=critical", "service=shop", "customer=cust1"]
WEB = ["alertname=WebDown", "severity=critical", "service=shop", "target=web2", "customer=cust1"]
DAYS = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
MONTHS = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october",
          "november", "december"]


def ok(msg):
    print("correct: " + msg)


def no(msg):
    print("not yet: " + msg)


def cfg():
    return yaml.safe_load(open(AM)) or {}


def routes_to(labels):
    r = subprocess.run(["amtool", "config", "routes", "test", f"--config.file={AM}", *labels],
                       capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError("amtool config routes test: " + (r.stderr or r.stdout).strip())
    return [x for x in r.stdout.strip().split(",") if x]


def walk(route):
    for r in route.get("routes") or []:
        yield r
        yield from walk(r)


# --- Alertmanager's time intervals, read the way its docs describe them (configuration, time_interval) ---------
def zone(name):
    if not name or name == "UTC":
        return timezone.utc
    if name == "Local":
        return datetime.now().astimezone().tzinfo
    return ZoneInfo(name)


def in_ranges(value, items, parse, wrap=None):
    for it in items:
        a, _, b = str(it).partition(":")
        lo, hi = parse(a), parse(b or a)
        if wrap and hi < lo:           # weekdays may wrap past Saturday
            if value >= lo or value <= hi:
                return True
        elif lo <= value <= hi:
            return True
    return False


def hhmm(s):
    h, m = str(s).split(":")
    return int(h) * 60 + int(m)


def interval_active(ti, t):
    """One entry of a time interval's list, at the instant t (aware datetime)."""
    lt = t.astimezone(zone(ti.get("location")))
    if ti.get("times"):
        m = lt.hour * 60 + lt.minute
        if not any(hhmm(x["start_time"]) <= m < hhmm(x["end_time"]) for x in ti["times"]):
            return False
    if ti.get("weekdays"):
        wd = (lt.weekday() + 1) % 7    # Sunday = 0, as in the docs
        if not in_ranges(wd, ti["weekdays"], lambda d: DAYS.index(d.strip().lower()), wrap=True):
            return False
    if ti.get("days_of_month"):
        last = ((lt.replace(day=28) + timedelta(days=4)).replace(day=1) - timedelta(days=1)).day
        if not in_ranges(lt.day, ti["days_of_month"], lambda d: int(d) if int(d) > 0 else last + 1 + int(d)):
            return False
    if ti.get("months"):
        if not in_ranges(lt.month, ti["months"], lambda d: int(d) if d.strip().isdigit() else MONTHS.index(d.strip().lower()) + 1):
            return False
    if ti.get("years"):
        if not in_ranges(lt.year, ti["years"], int):
            return False
    return True


def named_active(c, names, t):
    defs = {i["name"]: i.get("time_intervals") or [] for i in (c.get("time_intervals") or []) + (c.get("mute_time_intervals") or [])}
    for n in names:
        if n not in defs:
            raise RuntimeError(f"no time interval named {n}")
        if any(interval_active(ti, t) for ti in defs[n]):
            return True
    return False


def route_active(c, r, t):
    if r.get("active_time_intervals") and not named_active(c, r["active_time_intervals"], t):
        return False
    if r.get("mute_time_intervals") and named_active(c, r["mute_time_intervals"], t):
        return False
    return True


def ticket1():
    c = cfg()
    if "pager-jo" not in routes_to(SHOP):
        return no("a critical alert for the shop doesn't reach pager-jo any more: jo should still be paged in her working hours")
    jo = [r for r in walk(c.get("route") or {}) if r.get("receiver") == "pager-jo" and r.get("active_time_intervals")]
    if not jo:
        return no("no route to pager-jo is limited to her working hours (active_time_intervals)")
    office = ZoneInfo(OFFICE)
    sh = json.load(open(SHIFT))
    a, b = sh["start"] * 60, (sh["start"] + sh["hours"]) * 60      # minutes of the day in Denver; b may pass 24:00
    on_shift = lambda m: a <= m < b or a <= m + 24 * 60 < b
    for start in (datetime(2027, 1, 11, tzinfo=office), datetime(2027, 7, 12, tzinfo=office)):   # Mondays
        for k in range(7 * 48):
            local = start + timedelta(minutes=30 * k)
            local = local.replace(tzinfo=office)            # wall-clock steps in Denver, offset from the zone
            t = local.astimezone(timezone.utc)
            want = on_shift(local.hour * 60 + local.minute)
            for r in jo:
                got = route_active(c, r, t)
                if got != want:
                    return no(f"at {local.strftime('%a %b %d %H:%M %Z')} in Denver ({t.strftime('%H:%M')} UTC) jo's "
                              f"working-hours route is {'active: she would be paged' if got else 'not active: she would not be paged'}")
    ok(f"jo's working-hours route is active on her shift, {sh['start']:02d}:00 to {(sh['start'] + sh['hours']) % 24:02d}:00 "
       "Denver time, winter and summer, and never outside it")


def ticket2():
    shop, web = routes_to(SHOP), routes_to(WEB)
    if "pager-you" not in shop:
        return no(f"a ShopDownFromCustomer alert reaches {','.join(shop) or 'nothing'}, without pager-you")
    if web != shop:
        return no(f"a WebDown alert reaches {','.join(web) or 'nothing'}; a ShopDownFromCustomer alert {','.join(shop)}")
    ok(f"WebDown and ShopDownFromCustomer both reach {','.join(shop)}")


PAGER = "/etc/pyite-pager/pager.yaml"
ESCALATION = [("jo", 60), ("lee", 120)]   # the team's policy, as the scenario gives it


def ticket3():
    p = yaml.safe_load(open(PAGER)) or {}
    steps = [(str(st.get("to")), float(st.get("after"))) for st in p.get("escalation") or []]
    want = [(who, float(after)) for who, after in ESCALATION]
    show = lambda ss: ", ".join(f"{who} after {after:g} s" for who, after in ss) or "no steps"
    if steps != want:
        return no(f"a page nobody acknowledges goes on to {show(steps)}; the team's policy is {show(want)}")
    r = subprocess.run(["pyite-pager", "check", "-c", PAGER], capture_output=True, text=True)
    if r.returncode != 0:
        return no("the pager's file in use doesn't pass pyite-pager check: " + (r.stderr or r.stdout).strip())
    if pager_started() < os.stat(PAGER).st_mtime - 1:
        return no("the pager running now started before its file in use was last changed: it still has the old "
                  "escalation (oncall-alerts use yours restarts it)")
    ok(f"a page nobody acknowledges goes on to {show(steps)}, and to nobody else")


def pager_started():
    """When the running pyite-pager serve started (epoch seconds), from /proc; 0 if it isn't running."""
    btime = next(int(l.split()[1]) for l in open("/proc/stat") if l.startswith("btime"))
    best = 0
    for pid in filter(str.isdigit, os.listdir("/proc")):
        try:
            cmd = open(f"/proc/{pid}/cmdline", "rb").read().split(b"\0")
            if b"serve" not in cmd or not any(x.endswith(b"pyite-pager") for x in cmd):
                continue
            ticks = int(open(f"/proc/{pid}/stat").read().rsplit(")", 1)[1].split()[19])
        except (OSError, ValueError, IndexError):
            continue
        best = max(best, btime + ticks / os.sysconf("SC_CLK_TCK"))
    return best


if __name__ == "__main__":
    fn = {"ticket1": ticket1, "ticket2": ticket2, "ticket3": ticket3}
    a = sys.argv[1:]
    if not a or a[0] not in fn:
        print(__doc__)
        sys.exit(2)
    try:
        fn[a[0]]()
    except Exception as e:   # a missing file, a bad interval name: not yet, with why
        no(f"{type(e).__name__}: {e}")
EOF_ONCALL_TSHOOT_CHECK
chmod 755 /etc/oncall/files/oncall-tshoot-check
F=/etc/oncall/files
mkdir -p /etc/prometheus/rules /var/lib/prometheus /etc/alertmanager /var/lib/alertmanager /etc/pyite-pager \
         /etc/ntfy /var/lib/ntfy /var/lib/oncall /root/oncall
for t in oncall-alerts oncall-ticket oncall-tshoot-check oncall-routes-test; do install -m 755 $F/$t /usr/local/bin/$t; done

# The configuration in use starts as the team left it; your copies start the same (kept if they exist already).
cp $F/prometheus.yml /etc/prometheus/prometheus.yml
# First boot (nothing in use yet): the image ships its own default alertmanager.yml and pager.yaml; replace them (#1603)
if [ ! -f /var/lib/oncall/alerts-in-use ]; then
  cp $F/rules.yml /etc/prometheus/rules/copperleaf.yml
  cp $F/alertmanager-found.yml /etc/alertmanager/alertmanager.yml
  cp $F/pager.yaml /etc/pyite-pager/pager.yaml
fi
[ -f /root/oncall/alertmanager.yml ] || cp $F/alertmanager-found.yml /root/oncall/alertmanager.yml
[ -f /root/oncall/rules.yml ] || cp $F/rules.yml /root/oncall/rules.yml
[ -f /root/oncall/pager.yaml ] || cp $F/pager.yaml /root/oncall/pager.yaml
[ -f /var/lib/oncall/alerts-in-use ] || echo found > /var/lib/oncall/alerts-in-use
# amtool's defaults: this Alertmanager, so `amtool alert` and `amtool silence` need no --alertmanager.url
mkdir -p /root/.config/amtool
printf 'alertmanager.url: http://127.0.0.1:9093\n' > /root/.config/amtool/config.yml

pgrep -x prometheus >/dev/null || setsid sh -c 'exec prometheus --config.file=/etc/prometheus/prometheus.yml \
  --storage.tsdb.path=/var/lib/prometheus --storage.tsdb.retention.time=2d --web.listen-address=0.0.0.0:9090 \
  --web.enable-lifecycle >>/var/log/prometheus.log 2>&1' </dev/null >/dev/null 2>&1 &
pgrep -x alertmanager >/dev/null || setsid sh -c 'exec alertmanager --config.file=/etc/alertmanager/alertmanager.yml \
  --storage.path=/var/lib/alertmanager --web.listen-address=0.0.0.0:9093 --cluster.listen-address= \
  >>/var/log/alertmanager.log 2>&1' </dev/null >/dev/null 2>&1 &
cp /etc/ntfy/server.yml.pyite /etc/ntfy/server.yml 2>/dev/null
pgrep -x ntfy >/dev/null || setsid sh -c 'exec ntfy serve -c /etc/ntfy/server.yml >>/var/log/ntfy.out 2>&1' </dev/null >/dev/null 2>&1 &
pgrep -f 'pyite-pager serve' >/dev/null || setsid sh -c 'exec pyite-pager serve -c /etc/pyite-pager/pager.yaml >>/var/log/pyite-pager.log 2>&1' </dev/null >/dev/null 2>&1 &
pgrep -f /usr/local/bin/oncall-ticket >/dev/null || setsid sh -c 'exec /usr/local/bin/oncall-ticket >>/var/log/oncall-ticket.out 2>&1' </dev/null >/dev/null 2>&1 &

true
