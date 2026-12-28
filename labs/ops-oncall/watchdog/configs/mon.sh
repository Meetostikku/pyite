#!/bin/sh
# mon: Copperleaf's monitoring server on the ops LAN (192.168.0.12), and your terminal for oncall-watchdog.
#   Prometheus      scrapes ops-probe on cust1/cust2 and oncall-node on the routers and web servers; the rules in
#                   /etc/prometheus/rules/copperleaf.yml
#   Alertmanager    /etc/alertmanager/alertmanager.yml: who is told, and how (the team's routing by severity)
#   pyite-pager     turns a notification into a page, escalates, takes acknowledgements (/var/log/pyite-pager.jsonl)
#   ntfy            where the pages land (http://mon:2586/page-you, page-jo, page-lee)
#   oncall-ticket   Alertmanager's ticket receiver (an issue in netops/ops) and log receiver, port 9097
#   oncall-heartbeat  the lab's dead man's switch: watches the ntfy topic heartbeat, raises the alarm on page-you
#   oncall-alerts, oncall-routes-test, oncall-change, oncall-watchdog-check   configuration switch, routing tests,
#                   the lab's planned changes, the lab's checks
# No lab clock here: real time. The lab's files are in /etc/oncall/files; your working copies in /root/oncall.
# Programs run in the background (busybox setsid, then &) and log in UTC.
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
# Copperleaf's Alertmanager configuration, as the on-call team keeps it after the shift labs: critical alerts page
# the person on call, warnings open a ticket in netops/ops, everything else is logged. Nothing watches the path
# itself: if Alertmanager or the pager stops, nothing tells anyone.
route:
  receiver: log                 # anything no route below takes: logged, never a page
  group_by: [alertname, service]
  group_wait: 10s
  group_interval: 30s
  repeat_interval: 1h
  routes:
    - matchers: ['severity="critical"']
      receiver: pager
    - matchers: ['severity="warning"']
      receiver: ticket
inhibit_rules:
  # the shop down for a customer holds back the one-server alerts for the same service
  - source_matchers: ['alertname="ShopDownFromCustomer"']
    target_matchers: ['alertname="WebDown"']
    equal: [service]
receivers:
  - name: pager
    webhook_configs: [{url: "http://127.0.0.1:9095/alertmanager", send_resolved: true}]
  - name: ticket
    webhook_configs: [{url: "http://127.0.0.1:9097/ticket", send_resolved: true}]
  - name: log
    webhook_configs: [{url: "http://127.0.0.1:9097/log", send_resolved: true}]
EOF_ALERTMANAGER_FOUND_YML
chmod 644 /etc/oncall/files/alertmanager-found.yml
cat > /etc/oncall/files/pager.yaml <<'EOF_PAGER_YAML'
# pyite-pager (docs/ITOPS_COMPONENTS.md §2). You are on call all day this week; a page nobody acknowledges goes
# on to jo after 120 s and to lee after 240 s.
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
  cycle: {minutes: 1440, people: [you], anchor: "00:00"}
escalation:
  - {after: 120, to: jo}
  - {after: 240, to: lee}
severity: {critical: 5, warning: 3, info: 2}
notify_resolved: true
EOF_PAGER_YAML
chmod 644 /etc/oncall/files/pager.yaml
cat > /etc/oncall/files/oncall-alerts <<'EOF_ONCALL_ALERTS'
#!/bin/sh
# oncall-alerts: put an alerting configuration in use on mon (ops-oncall, oncall-watchdog).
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
# the pager first, so a notification the reloads cause finds it listening (a refused one waits for a retry)
pkill -f 'pyite-pager serve' 2>/dev/null || true
for i in $(seq 20); do pgrep -f 'pyite-pager serve' >/dev/null || break; sleep 0.2; done
setsid sh -c 'exec pyite-pager serve -c /etc/pyite-pager/pager.yaml >>/var/log/pyite-pager.log 2>&1' </dev/null >/dev/null 2>&1 &
for i in $(seq 50); do curl --max-time 20 --retry 3 -sf http://127.0.0.1:9095/healthz >/dev/null && break; sleep 0.2; done
curl --max-time 20 --retry 3 -sf -X POST http://127.0.0.1:9093/-/reload >/dev/null
curl --max-time 20 --retry 3 -sf -X POST http://127.0.0.1:9090/-/reload >/dev/null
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
cat > /etc/oncall/files/oncall-heartbeat <<'EOF_ONCALL_HEARTBEAT'
#!/usr/bin/env python3
"""oncall-heartbeat: the lab's dead man's switch (ops-oncall, oncall-watchdog). Standard library only.

  oncall-heartbeat status   fresh, stale or never seen, and when the last beat arrived
  oncall-heartbeat log      what the watcher saw and did (/var/log/oncall-heartbeat.jsonl)
  oncall-heartbeat watch    the watcher itself, started when mon boots

A beat is a message on the ntfy topic "heartbeat": the page pyite-pager sends when Alertmanager hands it the
always-firing Watchdog alert. The watcher reads that topic every 3 s with ntfy's poll API, so a beat counts only
if it came all the way through Prometheus, Alertmanager, the pager and ntfy.

  - No beat for more than 40 s: the heartbeat is stale. The watcher raises the alarm once, on its own path: it
    publishes straight to ntfy's topic page-you (no Prometheus, no Alertmanager, no pager) and logs it.
    Before the first beat it has ever seen, it raises nothing: there is nothing to miss yet.
  - A beat while stale: the heartbeat is back, and it says so on page-you too.
  - Each beat is a page in the pager with heartbeat as primary. The watcher acknowledges those pages as
    heartbeat, so a beat never escalates to jo.
"""
import json
import pathlib
import sys
import time
import urllib.request

NTFY, PAGER = "http://127.0.0.1:2586", "http://127.0.0.1:9095"
STALE = 40                      # seconds without a beat
STATE = pathlib.Path("/var/lib/oncall/heartbeat.json")
LOG = pathlib.Path("/var/log/oncall-heartbeat.jsonl")


def iso(t):
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(t))


def hms(t):
    return time.strftime("%H:%M:%S", time.gmtime(t))


def jlog(d):
    with LOG.open("a") as f:
        f.write(json.dumps({"ts": iso(time.time()), **d}) + "\n")


def http(method, url, body=None, timeout=5):
    req = urllib.request.Request(url, method=method, data=json.dumps(body).encode() if body is not None else None,
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read().decode()


def beats(since):
    """Times of the messages on the topic heartbeat since `since` (a duration or a message id), and the last id."""
    out, last = [], None
    for line in http("GET", f"{NTFY}/heartbeat/json?poll=1&since={since}").splitlines():
        m = json.loads(line)
        if m.get("event") == "message":
            out.append(m["time"])
            last = m["id"]
    return out, last


def alarm(title, message, tags):
    try:
        http("POST", NTFY + "/", {"topic": "page-you", "title": title, "message": message, "priority": 5, "tags": tags})
        return {"ok": True, "topic": "page-you"}
    except OSError as e:
        return {"ok": False, "topic": "page-you", "error": str(e)[:200]}


def ack_beats():
    try:
        pages = json.loads(http("GET", f"{PAGER}/api/pages?open=1"))
    except (OSError, ValueError):
        return                   # the pager is down: nothing to acknowledge
    for p in pages:
        if p.get("primary") == "heartbeat":
            try:
                http("POST", f"{PAGER}/api/pages/{p['id']}/ack", {"by": "heartbeat", "note": "beat seen by oncall-heartbeat"})
            except OSError:
                pass


def watch():
    st = json.loads(STATE.read_text()) if STATE.exists() else {"state": "never", "last_beat": None, "since": None}
    cursor = st.get("cursor") or "10m"
    while True:
        now = time.time()
        try:
            ts, last = beats(cursor)
            if last:
                cursor = last
            if ts:
                beat = max(ts)
                if st["state"] == "never":
                    jlog({"event": "first", "beat": iso(beat)})
                elif st["state"] == "stale":
                    gap = round(beat - st["last_beat"])
                    n = alarm("[heartbeat] back: the Watchdog's beat arrives again",
                              f"A beat came through at {hms(beat)} UTC, after {gap} s without one. Pages reach ntfy again.",
                              ["white_check_mark", "heartbeat"])
                    jlog({"event": "back", "beat": iso(beat), "silent_for": gap, "notice": n})
                st.update(state="fresh", last_beat=beat, since=st["since"] if st["state"] == "fresh" else beat)
        except (OSError, ValueError) as e:
            st["error"] = f"ntfy: {str(e)[:200]}"
        else:
            st.pop("error", None)
        if st["state"] == "fresh" and now - st["last_beat"] > STALE:
            age = round(now - st["last_beat"])
            a = alarm(f"[heartbeat] STALE: no beat for {age} s",
                      f"The Watchdog's beat has not reached ntfy since {hms(st['last_beat'])} UTC. Something between "
                      "Prometheus and ntfy is down, so no alert can page anyone that way. Sent by oncall-heartbeat, "
                      "straight to ntfy.", ["warning", "heartbeat"])
            jlog({"event": "stale", "last_beat": iso(st["last_beat"]), "age": age, "alarm": a})
            st.update(state="stale", since=now)
        ack_beats()
        st["checked"], st["cursor"] = now, cursor
        STATE.write_text(json.dumps(st) + "\n")
        time.sleep(3)


def status():
    if not STATE.exists():
        sys.exit("oncall-heartbeat: the watcher has not run yet")
    st, now = json.loads(STATE.read_text()), time.time()
    if now - st.get("checked", 0) > 10:
        print(f"oncall-heartbeat: the watcher last looked {round(now - st.get('checked', 0))} s ago: is it running?")
    if st["state"] == "never":
        print("heartbeat: never seen: no message on the ntfy topic heartbeat yet")
    elif st["state"] == "fresh":
        print(f"heartbeat: fresh, last beat {round(now - st['last_beat'])} s ago at {hms(st['last_beat'])} UTC "
              f"(stale after {STALE} s)")
    else:
        print(f"heartbeat: STALE since {hms(st['since'])} UTC, last beat {round(now - st['last_beat'])} s ago at "
              f"{hms(st['last_beat'])} UTC; the alarm went to page-you")
    if st.get("error"):
        print("  " + st["error"])


if __name__ == "__main__":
    what = sys.argv[1] if len(sys.argv) > 1 else "status"
    if what == "watch":
        watch()
    elif what == "status":
        status()
    elif what == "log":
        print(LOG.read_text().rstrip() if LOG.exists() else "(nothing yet)")
    else:
        print(__doc__)
        sys.exit(2)
EOF_ONCALL_HEARTBEAT
chmod 755 /etc/oncall/files/oncall-heartbeat
cat > /etc/oncall/files/oncall-change <<'EOF_ONCALL_CHANGE'
#!/usr/bin/env python3
"""oncall-change: start one of the lab's changes on Copperleaf's network (ops-oncall, oncall-watchdog).

  oncall-change isp2 [SECS]     isp2's planned maintenance: edge2's BGP session to isp2 is shut for SECS seconds
                                (default 30), then brought back (BGPPeerDown, a warning: a ticket)
  oncall-change deploy [SECS]   priya's deploy of the shop, which goes wrong: nginx stops on web1 and web2 for SECS
                                seconds (default 120), then starts again (ShopDownFromCustomer, critical: a page)
  oncall-change list            the changes started so far (/var/lib/oncall/changes.jsonl)

It asks oncall-node on the node for the fault and returns at once; the fault undoes itself. The checks read
the record it writes: when each change started and when it was due to end.
"""
import json
import pathlib
import sys
import time
import urllib.request

LOG = pathlib.Path("/var/lib/oncall/changes.jsonl")
CHANGES = {"isp2": (30, [("192.168.0.2", "bgp-blip?peer=100.64.2.0&secs={s}")], "edge2's BGP session to isp2 shut"),
           "deploy": (120, [("192.168.0.31", "outage?secs={s}"), ("192.168.0.32", "outage?secs={s}")],
                      "nginx stopped on web1 and web2")}


def hms(t):
    return time.strftime("%H:%M:%S", time.gmtime(t))


a = sys.argv[1:]
if a[:1] == ["list"]:
    for line in (LOG.read_text().splitlines() if LOG.exists() else []):
        c = json.loads(line)
        print(f"{c['change']:7} {hms(c['start'])}–{hms(c['end'])} UTC  {c['what']}")
    sys.exit(0)
if not a or a[0] not in CHANGES:
    print(__doc__)
    sys.exit(2)
default, faults, what = CHANGES[a[0]]
secs = int(a[1]) if len(a) > 1 else default
if not 10 <= secs <= 600:
    sys.exit("oncall-change: SECS between 10 and 600")
t = time.time()
for ip, f in faults:
    urllib.request.urlopen(urllib.request.Request(f"http://{ip}:9310/fault/{f.format(s=secs)}", method="POST", data=b""),
                           timeout=10).read()
LOG.parent.mkdir(parents=True, exist_ok=True)
with LOG.open("a") as fh:
    fh.write(json.dumps({"change": a[0], "start": round(t, 3), "end": round(t + secs, 3), "what": what}) + "\n")
print(f"{a[0]}: {what} at {hms(t)} UTC, back at {hms(t + secs)} UTC")
EOF_ONCALL_CHANGE
chmod 755 /etc/oncall/files/oncall-change
cat > /etc/oncall/files/oncall-watchdog-check <<'EOF_ONCALL_WATCHDOG_CHECK'
#!/usr/bin/env python3
"""oncall-watchdog-check: the oncall-watchdog lab's checks, run on mon. Each prints "correct: ..." or "not yet: ...".

  beat      in use: your rules with a Watchdog alert (vector(1)) firing in Prometheus, routed only to receiver
            heartbeat (the pager, ?to=heartbeat) at least every 20 s, and the heartbeat is fresh
  stale     the heartbeat went stale, the alarm reached page-you straight from oncall-heartbeat, and the beat
            came back afterward
  silence   a silence by you, with a comment, for BGPPeerDown on edge2 only, in place before isp2's change started,
            expired by hand after the change was over, and no BGPPeerDown ticket while it held
  outage    jo's long silence is expired and priya's deploy paged ShopDownFromCustomer after that
  guard     /root/oncall/silence-guard passes now, and flags a 3-hour silence but not a 1-hour one
Sources: the files in use, Prometheus's and Alertmanager's APIs, the heartbeat's and the pager's logs, ntfy's
topic page-you, oncall-ticket's log and the changes oncall-change recorded.
"""
import json
import pathlib
import re
import subprocess
import sys
import time
import urllib.request
from datetime import datetime

import yaml   # PyYAML is in pyite/host

AM, PAGER, RULES = "/etc/alertmanager/alertmanager.yml", "/etc/pyite-pager/pager.yaml", "/etc/prometheus/rules/copperleaf.yml"
AMURL = "http://127.0.0.1:9093"


def ok(msg):
    print("correct: " + msg)


def no(msg):
    print("not yet: " + msg)


def ts(x):
    return datetime.fromisoformat(re.sub(r"\.\d+", "", str(x)).replace("Z", "+00:00")).timestamp()


def get(url):
    with urllib.request.urlopen(url, timeout=10) as r:
        return json.loads(r.read().decode())


def jsonl(path):
    try:
        return [json.loads(l) for l in pathlib.Path(path).read_text().splitlines() if l.strip()]
    except (OSError, ValueError):
        return []


def in_use():
    try:
        return pathlib.Path("/var/lib/oncall/alerts-in-use").read_text().strip()
    except OSError:
        return "found"


def routes_to(labels, cfg=AM):
    r = subprocess.run(["amtool", "config", "routes", "test", f"--config.file={cfg}", *labels], capture_output=True, text=True)
    return r.stdout.strip().split(",") if r.returncode == 0 else []


def secs(d, default):
    if d is None:
        return default
    total = 0
    for n, u in re.findall(r"(\d+)(ms|s|m|h|d|w|y)", str(d)):
        total += int(n) * {"ms": 0.001, "s": 1, "m": 60, "h": 3600, "d": 86400, "w": 604800, "y": 31536000}[u]
    return total


def route_for(route, inherited, name):
    """The settings Alertmanager uses for the route whose receiver is `name` (children inherit timers)."""
    eff = {k: route.get(k, inherited.get(k)) for k in ("group_wait", "group_interval", "repeat_interval")}
    if route.get("receiver") == name:
        return eff
    for r in route.get("routes") or []:
        got = route_for(r, eff, name)
        if got:
            return got
    return None


def silences():
    return get(AMURL + "/api/v2/silences")


def beat():
    if in_use() != "yours":
        return no("the configuration in use is the one the team found: oncall-alerts use yours")
    bad = []
    rules = [r for g in (yaml.safe_load(open(RULES)) or {}).get("groups") or [] for r in g.get("rules") or []]
    wd = [r for r in rules if r.get("alert") == "Watchdog"]
    if not wd:
        return no("no alert rule named Watchdog in the rules in use")
    if re.sub(r"\s+", "", str(wd[0].get("expr"))) != "vector(1)":
        bad.append(f"the Watchdog's expr is {wd[0].get('expr')!r}: an always-firing alert is vector(1)")
    firing = [a for a in get("http://127.0.0.1:9090/api/v1/alerts")["data"]["alerts"]
              if a["labels"].get("alertname") == "Watchdog" and a["state"] == "firing"]
    if not firing:
        bad.append("Prometheus has no Watchdog alert firing")
    else:
        lbls = [f"{k}={v}" for k, v in firing[0]["labels"].items()]
        got = routes_to(lbls)
        if got != ["heartbeat"]:
            bad.append(f"the Watchdog goes to {','.join(got) or 'nothing'} (want heartbeat, and only heartbeat)")
    cfg = yaml.safe_load(open(AM))
    urls = [w.get("url", "") for rc in cfg.get("receivers") or [] if rc.get("name") == "heartbeat"
            for w in rc.get("webhook_configs") or []]
    if not any(":9095/alertmanager" in u and "to=heartbeat" in u for u in urls):
        bad.append("receiver heartbeat doesn't send to the pager with ?to=heartbeat")
    eff = route_for(cfg.get("route") or {}, {}, "heartbeat")
    if eff:
        gi, ri = secs(eff["group_interval"], 300), secs(eff["repeat_interval"], 14400)
        if max(gi, ri) > 20:
            bad.append(f"the heartbeat route repeats every {max(gi, ri):g} s (group_interval and repeat_interval): "
                       "the watcher calls it stale after 40 s, so beat at least every 20 s")
    if "heartbeat" not in ((yaml.safe_load(open(PAGER)) or {}).get("people") or {}):
        bad.append("the pager in use has no person heartbeat (people:)")
    if bad:
        return no("; ".join(bad))
    st = json.loads(pathlib.Path("/var/lib/oncall/heartbeat.json").read_text())
    if st.get("state") != "fresh":
        return no(f"oncall-heartbeat says {st.get('state')}: wait for a beat (oncall-heartbeat status)")
    ok(f"the Watchdog beats through the pager; last beat {round(time.time() - st['last_beat'])} s ago")


def stale():
    ev = jsonl("/var/log/oncall-heartbeat.jsonl")
    st = [e for e in ev if e.get("event") == "stale" and (e.get("alarm") or {}).get("ok")]
    if not st:
        return no("the heartbeat has not gone stale yet: stop the pager (pkill -f 'pyite-pager serve') and wait 40 s")
    s = st[-1]
    try:
        msgs = [json.loads(l) for l in urllib.request.urlopen("http://127.0.0.1:2586/page-you/json?poll=1&since=all",
                                                             timeout=10).read().decode().splitlines() if l.strip()]
    except OSError as e:
        return no(f"ntfy doesn't answer ({e})")
    if not any((m.get("title") or "").startswith("[heartbeat] STALE") and m["time"] >= ts(s["ts"]) - 2 for m in msgs):
        return no("no stale alarm on ntfy's topic page-you")
    back = [e for e in ev if e.get("event") == "back" and ts(e["ts"]) >= ts(s["ts"])]
    if not back:
        return no(f"stale since {s['ts'][11:19]}, and the beat has not come back: oncall-alerts use yours starts the pager")
    ok(f"stale at {s['ts'][11:19]} (alarm on page-you), back at {back[0]['beat'][11:19]} after {back[0]['silent_for']} s")


def matcher(s, name, value):
    return any(m["name"] == name and m["value"] == value and not m.get("isRegex") and m.get("isEqual", True)
               for m in s["matchers"])


def silence():
    changes = [c for c in jsonl("/var/lib/oncall/changes.jsonl") if c["change"] == "isp2"]
    if not changes:
        return no("isp2's change has not run (oncall-change isp2)")
    mine = [s for s in silences() if s["createdBy"] == "you" and matcher(s, "alertname", "BGPPeerDown")
            and matcher(s, "node", "edge2")]
    if not mine:
        return no("no silence by you (--author=you) with the matchers alertname=BGPPeerDown and node=edge2")
    tickets = [e for e in jsonl("/var/log/oncall-ticket.jsonl") if e.get("path") == "/ticket"
               and e.get("status") == "firing" and "BGPPeerDown" in (e.get("alerts") or [])]
    why = []
    for s in mine:
        a, b, u = ts(s["startsAt"]), ts(s["endsAt"]), ts(s["updatedAt"])
        if not (s.get("comment") or "").strip():
            why.append(f"{s['id'][:8]} has no comment"); continue
        if s["status"]["state"] != "expired" or abs(b - u) > 5 or u - a < 5:
            why.append(f"{s['id'][:8]} was not expired by hand (amtool silence expire)"); continue
        for c in changes:
            if a <= c["start"] and b >= c["end"] + 10:
                leak = [e for e in tickets if c["start"] <= ts(e["ts"]) <= b]
                if leak:
                    why.append(f"a BGPPeerDown ticket went out at {leak[0]['ts'][11:19]} while {s['id'][:8]} held")
                    continue
                return ok(f"silence {s['id'][:8]} by you held {time.strftime('%H:%M:%S', time.gmtime(a))}–"
                          f"{time.strftime('%H:%M:%S', time.gmtime(b))}, across isp2's change, and was expired by hand")
        else:
            why.append(f"{s['id'][:8]} did not cover isp2's change: in place before it started, expired at least 10 s "
                       "after it ended")
    no("; ".join(why))


def outage():
    jo = [s for s in silences() if s["createdBy"] == "jo"]
    if not jo:
        return no("jo's silence is not in Alertmanager")
    live = [s for s in jo if s["status"]["state"] != "expired"]
    if live:
        return no(f"jo's silence {live[0]['id'][:8]} is still {live[0]['status']['state']}")
    gone = max(ts(s["endsAt"]) for s in jo)
    deploys = [c for c in jsonl("/var/lib/oncall/changes.jsonl") if c["change"] == "deploy"]
    if not deploys:
        return no("priya's deploy has not run (oncall-change deploy)")
    for e in jsonl("/var/log/pyite-pager.jsonl"):
        if e.get("event") == "page" and ts(e["ts"]) >= max(gone - 1, deploys[0]["start"]) \
                and any(a.get("alertname") == "ShopDownFromCustomer" for a in e.get("alerts") or []):
            return ok(f"jo's silence expired at {time.strftime('%H:%M:%S', time.gmtime(gone))}; {e['page']} paged "
                      f"{e.get('primary')} for ShopDownFromCustomer at {e['ts'][11:19]}")
    no("no ShopDownFromCustomer page after jo's silence ended: is the shop still down? (oncall-change deploy again)")


def add(name, dur):
    r = subprocess.run(["amtool", "silence", "add", f"--alertmanager.url={AMURL}", f"alertname={name}",
                        "--author=oncall-watchdog-check", f"--comment=silence-guard test, {dur}", f"--duration={dur}"],
                       capture_output=True, text=True)
    return r.stdout.strip()


def guard():
    f = pathlib.Path("/root/oncall/silence-guard")
    if not f.exists():
        return no("no /root/oncall/silence-guard")
    run = lambda: subprocess.run([str(f)], capture_output=True, text=True, timeout=30)
    try:
        r = run()
        if r.returncode != 0:
            return no(f"silence-guard fails now (exit {r.returncode}); after jo's silence it should pass:\n{r.stdout.strip()}")
        long_id = add("GuardCheckLong", "3h")
        r = run()
        if r.returncode == 0 or long_id[:8] not in r.stdout:
            return no("silence-guard passes a 3-hour silence, or doesn't name its id (want exit 1 and the id)")
        subprocess.run(["amtool", "silence", "expire", f"--alertmanager.url={AMURL}", long_id], capture_output=True)
        add("GuardCheckShort", "1h")
        r = run()
        if r.returncode != 0:
            return no("silence-guard flags a 1-hour silence: the limit is 2 hours")
        ok("silence-guard flags a 3-hour silence by its id and lets a 1-hour one through")
    except (OSError, subprocess.TimeoutExpired) as e:
        no(f"silence-guard does not run: {e}")
    finally:
        for s in silences():
            if s["createdBy"] == "oncall-watchdog-check" and s["status"]["state"] != "expired":
                subprocess.run(["amtool", "silence", "expire", f"--alertmanager.url={AMURL}", s["id"]], capture_output=True)


if __name__ == "__main__":
    fn = {"beat": beat, "stale": stale, "silence": silence, "outage": outage, "guard": guard}
    a = sys.argv[1:]
    if not a or a[0] not in fn:
        print(__doc__)
        sys.exit(2)
    try:
        fn[a[0]]()
    except Exception as e:   # a missing file or a service still starting: not yet, with why
        no(f"{type(e).__name__}: {e}")
EOF_ONCALL_WATCHDOG_CHECK
chmod 755 /etc/oncall/files/oncall-watchdog-check
F=/etc/oncall/files
mkdir -p /etc/prometheus/rules /var/lib/prometheus /etc/alertmanager /var/lib/alertmanager /etc/pyite-pager \
         /etc/ntfy /var/lib/ntfy /var/lib/oncall /root/oncall
for t in oncall-alerts oncall-ticket oncall-routes-test oncall-heartbeat oncall-change oncall-watchdog-check; do
  install -m 755 $F/$t /usr/local/bin/$t
done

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

# --rules.alert.resend-delay=10s (default 1m): an alert whose send Prometheus lost, as when a reload is still
# finding Alertmanager again, goes out again 10 s later, not a minute later (#1902)
pgrep -x prometheus >/dev/null || setsid sh -c 'exec prometheus --config.file=/etc/prometheus/prometheus.yml \
  --storage.tsdb.path=/var/lib/prometheus --storage.tsdb.retention.time=2d --web.listen-address=0.0.0.0:9090 \
  --web.enable-lifecycle --rules.alert.resend-delay=10s >>/var/log/prometheus.log 2>&1' </dev/null >/dev/null 2>&1 &
pgrep -x alertmanager >/dev/null || setsid sh -c 'exec alertmanager --config.file=/etc/alertmanager/alertmanager.yml \
  --storage.path=/var/lib/alertmanager --web.listen-address=0.0.0.0:9093 --cluster.listen-address= \
  >>/var/log/alertmanager.log 2>&1' </dev/null >/dev/null 2>&1 &
cp /etc/ntfy/server.yml.pyite /etc/ntfy/server.yml 2>/dev/null
# mon's own programs (the pager publishing, the heartbeat watcher polling every 3 s) are exempt from ntfy's request
# limit: by default each address gets a bucket of 60 requests, refilled one every 5 s, then HTTP 429
printf 'visitor-request-limit-exempt-hosts: "127.0.0.1"\n' >> /etc/ntfy/server.yml
pgrep -x ntfy >/dev/null || setsid sh -c 'exec ntfy serve -c /etc/ntfy/server.yml >>/var/log/ntfy.out 2>&1' </dev/null >/dev/null 2>&1 &
pgrep -f 'pyite-pager serve' >/dev/null || setsid sh -c 'exec pyite-pager serve -c /etc/pyite-pager/pager.yaml >>/var/log/pyite-pager.log 2>&1' </dev/null >/dev/null 2>&1 &
pgrep -f /usr/local/bin/oncall-ticket >/dev/null || setsid sh -c 'exec /usr/local/bin/oncall-ticket >>/var/log/oncall-ticket.out 2>&1' </dev/null >/dev/null 2>&1 &
pgrep -f 'oncall-heartbeat watch' >/dev/null || setsid sh -c 'exec /usr/local/bin/oncall-heartbeat watch >>/var/log/oncall-heartbeat.out 2>&1' </dev/null >/dev/null 2>&1 &

# jo's silence from this morning's change (CHG-0412, the shop's servers moved to the new rack): made once, when
# the lab first boots. It matches every alert of the shop, and it lasts 30 days.
( for i in $(seq 60); do curl --max-time 20 --retry 3 -sf http://127.0.0.1:9093/-/ready >/dev/null && break; sleep 1; done
  [ -s /var/lib/oncall/jo-silence ] || amtool silence add --alertmanager.url=http://127.0.0.1:9093 service=shop \
    --author=jo --comment="CHG-0412: web1 and web2 move to the new rack; shop alerts expected during the move" \
    --duration=720h > /var/lib/oncall/jo-silence ) >/var/log/oncall-boot.log 2>&1 &
true
