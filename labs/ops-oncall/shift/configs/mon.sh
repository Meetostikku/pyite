#!/bin/sh
# mon: Copperleaf's monitoring server on the ops LAN (192.168.0.12), and your terminal for this series.
#   Prometheus     scrapes ops-probe on cust1/cust2 and oncall-node on the routers and web servers; the rules in
#                  /etc/prometheus/rules/copperleaf.yml
#   Alertmanager   /etc/alertmanager/alertmanager.yml: who is told, and how (as found: everything to the pager)
#   pyite-pager    turns a notification into a page, escalates, takes acknowledgments (/var/log/pyite-pager.jsonl)
#   ntfy           where the pages land (http://mon:2586/page-you, page-jo, page-lee)
#   oncall-ticket  Alertmanager's ticket receiver (an issue in netops/ops) and log receiver, port 9097
#   oncall-clock, oncall-alerts, oncall-shift   the lab's clock, configuration switch and shift player
# The lab's files are in /etc/oncall/files; your working copies in /root/oncall. Programs run in the background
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
# Copperleaf's Alertmanager configuration as the on-call team found it: every alert, whatever its severity, goes to
# the pager, which pages whoever it thinks is on call (you, all day). Each alert is its own group ('...': every
# label), and an alert that stays firing is sent again every 2 minutes.
route:
  receiver: pager
  group_by: ['...']
  group_wait: 5s
  group_interval: 30s
  repeat_interval: 2m
receivers:
  - name: pager
    webhook_configs: [{url: "http://127.0.0.1:9095/alertmanager", send_resolved: true}]
# The lab's compressed clock: oncall-clock reset writes the time intervals here (you-shift, jo-shift,
# quiet-hours, office-hours). Leave the two marker lines in place.
# oncall-clock: begin
# oncall-clock: end
EOF_ALERTMANAGER_FOUND_YML
chmod 644 /etc/oncall/files/alertmanager-found.yml
cat > /etc/oncall/files/pager.yaml <<'EOF_PAGER_YAML'
# pyite-pager (docs/ITOPS_COMPONENTS.md §2): between Alertmanager and ntfy. As found: you are on call all day and
# a page nobody acknowledges stays with you; nobody else is ever told.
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
escalation: []
severity: {critical: 5, warning: 3, info: 2}
notify_resolved: true
EOF_PAGER_YAML
chmod 644 /etc/oncall/files/pager.yaml
cat > /etc/oncall/files/oncall-clock <<'EOF_ONCALL_CLOCK'
#!/usr/bin/env python3
"""oncall-clock: the lab's compressed clock (ops-oncall). A day on Copperleaf's rotation is hours; here it is minutes.

  oncall-clock reset    start a lab day at the next full minute (UTC) and write the rotation for the 24 hours after it
  oncall-clock show     who is on call now, and when the next shift starts

A lab day is 20 minutes: four shifts of 5 minutes, you, jo, you, jo. Its first 10 minutes are the working day,
its last 10 the night: quiet hours. Alertmanager names those windows in time_intervals (UTC: no location):

  you-shift     the minutes you hold the pager       jo-shift     jo's minutes
  quiet-hours   the night half of every lab day      office-hours the day half

reset rewrites the block between "# oncall-clock: begin" and "# oncall-clock: end" in every file that has one
(/etc/alertmanager/alertmanager.yml and your copy, /root/oncall/alertmanager.yml), reloads Alertmanager, and
writes /var/lib/oncall/clock.json ({t0, day, shift, quiet}) for the Runs tab and the checks.
"""
import json
import pathlib
import sys
import time
import urllib.request

DAY, SHIFT = 1200, 300           # seconds: a lab day, one shift
PEOPLE = ["you", "jo"]
QUIET = [[600, 1200]]            # the night: seconds into each lab day
FILES = ["/etc/alertmanager/alertmanager.yml", "/root/oncall/alertmanager.yml"]
CLOCK = pathlib.Path("/var/lib/oncall/clock.json")
BEGIN, END = "# oncall-clock: begin", "# oncall-clock: end"


def hhmm(m):
    return f"{m // 60:02d}:{m % 60:02d}"


def ranges(t0, keep):
    """Clock-time ranges (minutes of the UTC day) for the 24 h after t0 where keep(seconds into the lab day) holds."""
    start_min = int(t0 // 60) % 1440
    out = []
    for k in range(0, 1440):          # minute by minute, merged
        off = (k * 60) % DAY
        if keep(off):
            m = (start_min + k) % 1440
            if out and out[-1][1] == m:
                out[-1][1] = m + 1
            else:
                out.append([m, m + 1])
    if len(out) > 1 and out[0][0] == 0 and out[-1][1] == 1440:
        pass                           # a range across midnight stays two ranges: times can't wrap
    return out


def block(t0):
    def who(off):
        return PEOPLE[(off // SHIFT) % len(PEOPLE)]
    quiet = lambda off: any(a <= off < b for a, b in QUIET)
    iv = {"you-shift": lambda off: who(off) == "you", "jo-shift": lambda off: who(off) == "jo",
          "quiet-hours": quiet, "office-hours": lambda off: not quiet(off)}
    lines = [BEGIN, f"# written by oncall-clock reset; the lab day started {time.strftime('%H:%M', time.gmtime(t0))} UTC",
             "time_intervals:"]
    for name, keep in iv.items():
        lines += [f"  - name: {name}", "    time_intervals:", "      - times:"]
        for a, b in ranges(t0, keep):
            lines.append(f"          - {{start_time: '{hhmm(a)}', end_time: '{hhmm(b)}'}}")
    lines.append(END)
    return "\n".join(lines) + "\n"


def rewrite(path, text):
    p = pathlib.Path(path)
    if not p.exists():
        return False
    s = p.read_text()
    if BEGIN not in s or END not in s:
        return False
    a, b = s.index(BEGIN), s.index(END) + len(END)
    p.write_text(s[:a] + text.rstrip("\n") + s[b:])
    return True


def reload_am():
    try:
        urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:9093/-/reload", method="POST"), timeout=10)
    except OSError as e:
        print(f"oncall-clock: Alertmanager did not reload: {e}", file=sys.stderr)


def reset():
    t0 = (int(time.time()) // 60 + 1) * 60
    text = block(t0)
    for f in FILES:
        rewrite(f, text)
    CLOCK.parent.mkdir(parents=True, exist_ok=True)
    CLOCK.write_text(json.dumps({"t0": t0, "day": DAY, "shift": SHIFT, "people": PEOPLE, "quiet": QUIET}) + "\n")
    reload_am()
    print(f"lab day starts {time.strftime('%H:%M:%S', time.gmtime(t0))} UTC: you until "
          f"{time.strftime('%H:%M', time.gmtime(t0 + SHIFT))}, then jo; night (quiet hours) from "
          f"{time.strftime('%H:%M', time.gmtime(t0 + QUIET[0][0]))}")
    return t0


def show():
    c = json.loads(CLOCK.read_text())
    now = time.time()
    off = (now - c["t0"]) % c["day"]
    who = c["people"][int(off // c["shift"]) % len(c["people"])]
    nxt = now + c["shift"] - off % c["shift"]
    night = any(a <= off < b for a, b in c["quiet"])
    print(f"now {time.strftime('%H:%M:%S', time.gmtime(now))} UTC: {who} on call, {'night (quiet hours)' if night else 'working day'}; "
          f"next shift at {time.strftime('%H:%M', time.gmtime(nxt))}")


if __name__ == "__main__":
    what = sys.argv[1] if len(sys.argv) > 1 else "show"
    if what == "reset":
        reset()
    elif what == "show":
        show()
    elif what == "block":   # the block for the lab day in force (clock.json), else for a day starting now
        t0 = json.loads(CLOCK.read_text())["t0"] if CLOCK.exists() else (int(time.time()) // 60 + 1) * 60
        print(block(t0), end="")
    else:
        print(__doc__)
        sys.exit(2)
EOF_ONCALL_CLOCK
chmod 755 /etc/oncall/files/oncall-clock
cat > /etc/oncall/files/oncall-alerts <<'EOF_ONCALL_ALERTS'
#!/bin/sh
# oncall-alerts: put an alerting configuration in use on mon (ops-oncall).
#
#   oncall-alerts use found   the configuration as the team found it (/etc/oncall/files: alertmanager-found.yml,
#                             rules.yml, pager.yaml)
#   oncall-alerts use yours   your copy in /root/oncall: alertmanager.yml, rules.yml, pager.yaml
#   oncall-alerts which       which one is in use
#
# It checks the files first (amtool check-config, promtool check rules, pyite-pager check) and changes nothing if
# one fails. Then it copies them into place, writes the lab clock's time intervals into Alertmanager's file,
# and reloads Alertmanager and Prometheus and restarts the pager (which rebuilds its pages from its log).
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
# the clock's block, as oncall-clock wrote it last, goes into the copy before it is checked
python3 - "$tmp/alertmanager.yml" <<'PY'
import sys
B, E = "# oncall-clock: begin", "# oncall-clock: end"
import subprocess
live = subprocess.run(["oncall-clock", "block"], capture_output=True, text=True).stdout   # the rotation now in force (#1603)
new = open(sys.argv[1]).read()
if B in live and E in live and B in new and E in new:
    blk = live[live.index(B):live.index(E) + len(E)]
    new = new[:new.index(B)] + blk + new[new.index(E) + len(E):]
    open(sys.argv[1], "w").write(new)
PY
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
echo "$(date +%s) $2" >> /var/lib/oncall/alerts-history   # when each went into use (oncall-check ticket reads it)
echo "in use: $2 (Alertmanager and Prometheus reloaded, the pager restarted)"
EOF_ONCALL_ALERTS
chmod 755 /etc/oncall/files/oncall-alerts
cat > /etc/oncall/files/oncall-shift <<'EOF_ONCALL_SHIFT'
#!/usr/bin/env python3
"""oncall-shift: play the lab's scripted shift on Copperleaf's network (ops-oncall, oncall-shift-fatigue).

  oncall-shift play [--short] [--json]   reset the lab clock, then play the shift's faults through oncall-node
                                         on each node; --short plays them in about 70 s (tests; no clock reset)
  oncall-shift list                      the shifts played so far (/var/lib/oncall/shifts.jsonl)
  oncall-shift pages [ID]                what the pager logged in a shift's window (default: the last one)

The shift (seconds from the lab day's start; the real time is compressed, see oncall-clock):
     30  core1's link to core2 flaps: down 15 s, up 30 s, four times           LinkDown
    150  /var/log/shop on web1 starts filling (to 92 %)                        DiskFilling
    330  edge2's BGP session to isp2 is shut for 45 s                          BGPPeerDown
    600  web1's log is cleaned (the night starts: quiet hours)
    630  a bad deploy stops nginx on web1 and web2 for 150 s: the real outage   ShopDownFromCustomer, WebDown
    900  the shift ends
Every fault undoes itself; the play also resets every node at its start and its end. With --json it prints one
JSON line per fault as it starts and a last line with the shift's id, start and end (the Runs tab reads them).
"""
import json
import pathlib
import sys
import threading
import time
import urllib.request

NODES = {"core1": "192.168.0.3", "edge2": "192.168.0.2", "web1": "192.168.0.31", "web2": "192.168.0.32",
         "edge1": "192.168.0.1", "core2": "192.168.0.4"}
FULL = {"end": 900, "faults": [
    (30, "flap", "core1", "flap?iface=eth3&times=4&down=15&up=30", "core1–core2 link flaps (4 times)", False),
    (150, "disk", "web1", "disk-fill?pct=92", "web1's /var/log/shop fills up", False),
    (330, "bgp", "edge2", "bgp-blip?peer=100.64.2.0&secs=45", "edge2's BGP session to isp2 down 45 s", False),
    (600, "clean", "web1", "disk-clean", "web1's log is cleaned", False),
    (630, "outage", "web1+web2", "outage?secs=150", "a bad deploy stops nginx on web1 and web2 (150 s)", True)]}
SHORT = {"end": 70, "faults": [   # the same faults, squeezed for a test: no clock reset, no quiet hours
    (2, "flap", "core1", "flap?iface=eth3&times=1&down=8&up=1", "core1–core2 link goes down for 8 s", False),
    (3, "disk", "web1", "disk-fill?pct=92", "web1's /var/log/shop fills up", False),
    (5, "bgp", "edge2", "bgp-blip?peer=100.64.2.0&secs=15", "edge2's BGP session to isp2 down 15 s", False),
    (15, "outage", "web1+web2", "outage?secs=45", "a bad deploy stops nginx on web1 and web2 (45 s)", True),
    (65, "clean", "web1", "disk-clean", "web1's log is cleaned", False)]}
SHIFTS = pathlib.Path("/var/lib/oncall/shifts.jsonl")
PAGER_LOG = pathlib.Path("/var/log/pyite-pager.jsonl")


def fault(node, what):
    req = urllib.request.Request(f"http://{NODES[node]}:9310/fault/{what}", method="POST", data=b"")
    with urllib.request.urlopen(req, timeout=10) as r:
        return json.loads(r.read().decode())


def say(js, d, text):
    print(json.dumps(d) if js else text, flush=True)


def play(short, js):
    plan = SHORT if short else FULL
    for n in NODES:
        fault(n, "reset")
    if short:
        t0 = time.time() + 1
    else:
        import subprocess
        subprocess.run(["oncall-clock", "reset"], check=True, stdout=subprocess.DEVNULL if js else None)
        t0 = json.loads(pathlib.Path("/var/lib/oncall/clock.json").read_text())["t0"]
    sid = time.strftime("shift-%Y%m%dT%H%M%SZ", time.gmtime(t0))
    if not js:
        print(f"{sid}: the shift starts at {time.strftime('%H:%M:%S', time.gmtime(t0))} UTC; "
              f"{plan['end']} s of faults follow", flush=True)
    while time.time() < t0:
        time.sleep(0.2)
    for at, fid, nodes, what, label, outage in plan["faults"]:
        while time.time() < t0 + at:
            time.sleep(0.2)
        ts = time.time()
        for n in nodes.split("+"):
            fault(n, what)
        d = {"fault": fid, "label": label, "node": nodes.split("+")[0], "ts": round(ts, 3)}
        if outage:
            d["outage"] = True
        say(js, d, f"{time.strftime('%H:%M:%S', time.gmtime(ts))} +{at:>3} s  {label}")
    while time.time() < t0 + plan["end"]:
        time.sleep(0.5)
    for n in NODES:
        fault(n, "reset")
    end = time.time()
    rec = {"shift": sid, "start": t0, "end": round(end, 3), "short": short}
    SHIFTS.parent.mkdir(parents=True, exist_ok=True)
    try:
        rec["alerts"] = pathlib.Path("/var/lib/oncall/alerts-in-use").read_text().strip()
    except OSError:
        rec["alerts"] = "found"
    with SHIFTS.open("a") as f:
        f.write(json.dumps(rec) + "\n")
    say(js, rec, f"{sid} ended at {time.strftime('%H:%M:%S', time.gmtime(end))} UTC ({rec['alerts']} alerts); "
                 f"oncall-shift pages shows what paged")


def shifts():
    try:
        return [json.loads(l) for l in SHIFTS.read_text().splitlines() if l.strip()]
    except OSError:
        return []


def pages(sid=None):
    ss = shifts()
    s = next((x for x in ss if x["shift"] == sid), None) if sid else (ss[-1] if ss else None)
    if not s:
        sys.exit("no such shift (oncall-shift list)")
    from datetime import datetime
    def ts(x):
        return datetime.fromisoformat(x.replace("Z", "+00:00")).timestamp()
    n = 0
    for line in PAGER_LOG.read_text().splitlines():
        e = json.loads(line)
        t = ts(e["ts"])
        if e.get("event") == "page" and s["start"] <= t <= s["end"]:
            n += 1
            names = ", ".join(sorted({a.get("alertname", "?") for a in e.get("alerts", [])}))
            print(f"{e['ts'][11:19]}  +{t - s['start']:5.0f} s  {e['page']}  {e.get('severity', ''):8} {names}"
                  f"{'  (dup of ' + e['dup_of'] + ')' if e.get('dup_of') else ''}")
    print(f"{n} pages in {s['shift']} ({s.get('alerts', 'found')} alerts)")


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["play"]:
        play("--short" in a, "--json" in a)
    elif a[:1] == ["list"]:
        for s in shifts():
            print(f"{s['shift']}  {time.strftime('%H:%M:%S', time.gmtime(s['start']))}–{time.strftime('%H:%M:%S', time.gmtime(s['end']))}"
                  f"  {'short' if s.get('short') else 'full'}  {s.get('alerts', 'found')} alerts")
    elif a[:1] == ["pages"]:
        pages(a[1] if len(a) > 1 else None)
    else:
        print(__doc__)
        sys.exit(2)
EOF_ONCALL_SHIFT
chmod 755 /etc/oncall/files/oncall-shift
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
cat > /etc/oncall/files/oncall-check <<'EOF_ONCALL_CHECK'
#!/usr/bin/env python3
"""oncall-check: the oncall-shift series' checks, run on mon (ops-oncall). Each prints "correct: ..." or "not yet: ...".

  route        the configuration in use is yours; critical alerts route to pager-you and pager-jo, each only in
               its shift (active_time_intervals), warnings to ticket, info to log
  tests        /root/oncall/routes-test.txt passes oncall-routes-test, with a line for each severity
  ticket       Alertmanager's ticket receiver opened an issue (label alert) in netops/ops after your routes
               went into use
  paged        a critical alert paged, through pager-you or pager-jo, the person the clock had on call
  escalation   the pager in use escalates to jo after 60 s, then lee after 120 s
  escalated    a page nobody acknowledged went on to jo (an escalation step in the pager's log)
  acked        you acknowledged a page with a note
  handover     an issue by you labeled handover, whose "## Open", "## Watch" and "## Done this shift" sections
               each list something
  tuned        your configuration: one page per outage (no '...' grouping), a repeat_interval on the pager's
               routes longer than the shift's outage, and WebDown inhibited under ShopDownFromCustomer for the
               same service
  shifts       a shift with your configuration, after one with the found one, paged at most half as often and
               still paged the outage
Sources: the files in use, the pager's log, the clock file, the shifts the player recorded and Gitea's API.
"""
import base64
import json
import pathlib
import re
import subprocess
import sys
import urllib.request
from datetime import datetime

import yaml   # PyYAML is in pyite/host

AM = "/etc/alertmanager/alertmanager.yml"
PAGER = "/etc/pyite-pager/pager.yaml"
LOG = pathlib.Path("/var/log/pyite-pager.jsonl")
GITEA = "http://192.168.0.11:3000/api/v1"
AUTH = "Basic " + base64.b64encode(b"admin:Admin-lab-pw1").decode()   # the lab's test admin account


def ok(msg):
    print("correct: " + msg)


def no(msg):
    print("not yet: " + msg)


def ts(x):
    return datetime.fromisoformat(str(x).replace("Z", "+00:00")).timestamp()


def events():
    try:
        return [json.loads(l) for l in LOG.read_text().splitlines() if l.strip()]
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


def gitea(path):
    req = urllib.request.Request(GITEA + path, headers={"Authorization": AUTH})
    with urllib.request.urlopen(req, timeout=15) as r:
        return json.loads(r.read().decode())


def walk(route):
    yield route
    for r in route.get("routes") or []:
        yield from walk(r)


def route():
    if in_use() != "yours":
        return no("the configuration in use is the one the team found: oncall-alerts use yours")
    cfg = yaml.safe_load(open(AM))
    crit = [r for r in routes_to(["alertname=ShopDownFromCustomer", "severity=critical", "service=shop", "customer=cust1"])
            if r != "resolver"]   # fatigue's resolver route pages nobody
    warn = routes_to(["alertname=DiskFilling", "severity=warning", "service=shop", "node=web1"])
    info = routes_to(["alertname=LinkDown", "severity=info", "service=network", "node=core1"])
    bad = []
    if sorted(crit) != ["pager-jo", "pager-you"]:
        bad.append(f"a critical alert goes to {','.join(crit) or 'nothing'} (want pager-you and pager-jo)")
    if warn != ["ticket"]:
        bad.append(f"a warning goes to {','.join(warn) or 'nothing'} (want ticket)")
    if info != ["log"]:
        bad.append(f"an info alert goes to {','.join(info) or 'nothing'} (want log)")
    want = {"pager-you": "you-shift", "pager-jo": "jo-shift"}
    for r in walk(cfg.get("route") or {}):
        w = want.get(r.get("receiver"))
        if w and w not in (r.get("active_time_intervals") or []):
            bad.append(f"the route to {r['receiver']} is not limited to {w} (active_time_intervals)")
    urls = {rc["name"]: [w.get("url", "") for w in rc.get("webhook_configs") or []] for rc in cfg.get("receivers") or []}
    for rc, who in (("pager-you", "you"), ("pager-jo", "jo")):
        if not any(f"to={who}" in u and ":9095/alertmanager" in u for u in urls.get(rc, [])):
            bad.append(f"receiver {rc} doesn't send to the pager with ?to={who}")
    if not any(":9097/ticket" in u for u in urls.get("ticket", [])):
        bad.append("receiver ticket doesn't send to oncall-ticket's /ticket")
    if not any(":9097/log" in u for u in urls.get("log", [])):
        bad.append("receiver log doesn't send to oncall-ticket's /log")
    ok("critical to the person on call, warnings to tickets, info to the log") if not bad else no("; ".join(bad))


def tests():
    f = pathlib.Path("/root/oncall/routes-test.txt")
    if not f.exists():
        return no("no /root/oncall/routes-test.txt")
    r = subprocess.run(["oncall-routes-test", str(f)], capture_output=True, text=True)
    sev = {w.split("=", 1)[1] for l in f.read_text().splitlines() if l.strip() and not l.startswith("#")
           for w in l.split()[1:] if w.startswith("severity=")}
    if r.returncode != 0:
        return no("oncall-routes-test fails:\n" + r.stdout.strip())
    if not {"critical", "warning", "info"} <= sev:
        return no(f"the file tests severities {', '.join(sorted(sev)) or 'none'}; test critical, warning and info")
    ok(r.stdout.strip().splitlines()[-1])


def yours_since():
    """When your configuration first went into use (oncall-alerts' history), or None."""
    try:
        for l in pathlib.Path("/var/lib/oncall/alerts-history").read_text().splitlines():
            t, _, which = l.partition(" ")
            if which.strip() == "yours":
                return float(t)
    except (OSError, ValueError):
        pass
    if in_use() == "yours":
        return pathlib.Path("/var/lib/oncall/alerts-in-use").stat().st_mtime
    return None


def ticket():
    since = yours_since()
    if since is None:
        return no("your routes have not been in use yet: oncall-alerts use yours")
    try:
        iss = gitea("/repos/netops/ops/issues?type=issues&state=all&labels=alert&limit=50")
    except OSError as e:
        return no(f"Gitea doesn't answer ({e})")
    mine = [i for i in iss if i["user"]["login"] == "alertmanager" and ts(i["created_at"]) >= since - 1]
    ok(f"#{mine[0]['number']} {mine[0]['title']}") if mine else \
        no("no issue labeled alert from Alertmanager's ticket receiver in netops/ops since your routes went into use")


def oncall_at(t):
    c = json.loads(pathlib.Path("/var/lib/oncall/clock.json").read_text())
    off = (t - c["t0"]) % c["day"]
    return c["people"][int(off // c["shift"]) % len(c["people"])]


def paged():
    for e in events():
        if e.get("event") == "page" and e.get("receiver") in ("pager-you", "pager-jo") and e.get("severity") == "critical":
            who = e.get("primary")
            if who == oncall_at(ts(e["ts"])) and e["receiver"] == f"pager-{who}":
                return ok(f"{e['page']} paged {who}, on call at {e['ts'][11:19]}")
    no("no critical page through pager-you or pager-jo to the person on call (amtool alert add ... severity=critical)")


def escalation():
    steps = (yaml.safe_load(open(PAGER)) or {}).get("escalation") or []

    def secs(x):
        try:
            return float(x)
        except (TypeError, ValueError):
            return None
    got = [(s.get("to"), secs(s.get("after"))) for s in steps]
    have = ", ".join(f"{t} after {a:g} s" if a is not None else f"{t} after {s.get('after')}" for (t, a), s in zip(got, steps))
    ok("escalation " + " -> ".join(f"{s.get('to')} after {s.get('after')} s" for s in steps)) \
        if got[:2] == [("jo", 60.0), ("lee", 120.0)] \
        else no(f"the pager in use escalates to {have or 'nobody'} (want jo after 60 s, then lee after 120 s; "
                "oncall-alerts use yours)")


def escalated():
    tests = {e.get("page") for e in events() if e.get("event") == "page" and e.get("source") == "test"}
    for e in events():
        if e.get("event") == "send" and e.get("page") in tests and e.get("to") == "jo" \
                and isinstance(e.get("step"), int) and e["step"] >= 1 \
                and e.get("kind", "page") == "page":
            return ok(f"{e['page']} went on to jo at {e['ts'][11:19]} (step {e['step']})")
    no("no page went on to jo: send a test page and leave it unacknowledged (pyite-pager test --to you ...)")


def acked():
    for e in events():
        if e.get("event") == "ack" and e.get("by") == "you" and (e.get("note") or "").strip():
            return ok(f"you acknowledged {e['page']}: {e['note']}")
    no("no acknowledgment by you with a note (pyite-pager ack <id> --by you --note '...')")


def handover():
    try:
        iss = gitea("/repos/netops/ops/issues?type=issues&state=all&labels=handover&limit=50")
    except OSError as e:
        return no(f"Gitea doesn't answer ({e})")
    for i in iss:
        if i["user"]["login"] != "you":
            continue
        body = "\n" + (i.get("body") or "")
        missing = []
        for sec in ("## Open", "## Watch", "## Done this shift"):
            part = body.split("\n" + sec, 1)[1].split("\n## ", 1)[0] if "\n" + sec in body else ""
            if not any(l.strip().startswith(("-", "*")) for l in part.splitlines()):
                missing.append(f"'{sec}'")
        if not missing:
            return ok(f"#{i['number']} {i['title']}")
        return no(f"#{i['number']} has no {', '.join(missing)} section with a list item")
    no("no issue by you labeled handover in netops/ops")


OUTAGE_S = 150   # the full shift's outage (oncall-shift: outage?secs=150)


def duration(x):
    """A Prometheus duration (90s, 2m, 1h30m, 1d) in seconds."""
    units = {"ms": 0.001, "s": 1, "m": 60, "h": 3600, "d": 86400, "w": 604800, "y": 31536000}
    parts = re.findall(r"(\d+)(ms|s|m|h|d|w|y)", str(x))
    if not parts or "".join(n + u for n, u in parts) != str(x).strip():
        raise ValueError(f"not a duration: {x!r}")
    return sum(int(n) * units[u] for n, u in parts)


def pager_repeats(route, inherited=4 * 3600):
    rep = duration(route["repeat_interval"]) if route.get("repeat_interval") is not None else inherited
    out = {route["receiver"]: rep} if route.get("receiver") in ("pager-you", "pager-jo") else {}
    for r in route.get("routes") or []:
        for k, v in pager_repeats(r, rep).items():
            out[k] = min(v, out.get(k, v))
    return out


def tuned():
    if in_use() != "yours":
        return no("the configuration in use is the one the team found: oncall-alerts use yours")
    cfg = yaml.safe_load(open(AM))
    bad = []
    gb = [r.get("group_by") for r in walk(cfg.get("route") or {}) if r.get("group_by") is not None]
    if any("..." in g for g in gb):
        bad.append("a route still groups by '...': every alert is a page of its own")
    inh = [r for r in cfg.get("inhibit_rules") or []
           if any("ShopDownFromCustomer" in m for m in r.get("source_matchers") or [])
           and any("WebDown" in m for m in r.get("target_matchers") or []) and "service" in (r.get("equal") or [])]
    if not inh:
        bad.append("no inhibit rule: ShopDownFromCustomer (source) holding back WebDown (target), equal: [service]")
    # the repeat_interval each pager route runs with (a child route inherits its parent's; Alertmanager's default 4h)
    for rc, rep in pager_repeats(cfg.get("route") or {}).items():
        if rep <= OUTAGE_S:
            bad.append(f"the route to {rc} sends a firing page again every {rep:g} s: no longer than the shift's "
                       f"{OUTAGE_S} s outage, so it pages twice for one problem (repeat_interval)")
    res = [r for r in walk(cfg.get("route") or {}) if r.get("receiver") == "resolver"]
    urls = [w.get("url", "") for rc in cfg.get("receivers") or [] if rc.get("name") == "resolver"
            for w in rc.get("webhook_configs") or []]
    if not res or any(r.get("active_time_intervals") or r.get("mute_time_intervals") for r in res) \
            or "resolver" not in routes_to(["alertname=ShopDownFromCustomer", "severity=critical", "service=shop"]) \
            or not any(":9097/resolved" in u for u in urls):
        bad.append("no unmuted route for critical alerts to receiver resolver (oncall-ticket's /resolved): a page "
                   "from the last shift would never hear that its alert ended")
    ok("grouped by what matters, no repeat within the outage, WebDown held back under it, every ending reaches the "
       "pager") if not bad \
        else no("; ".join(bad))


def shifts():
    try:
        ss = [json.loads(l) for l in pathlib.Path("/var/lib/oncall/shifts.jsonl").read_text().splitlines() if l.strip()]
    except OSError:
        ss = []
    ev = events()

    def count(s):
        ps = [e for e in ev if e.get("event") == "page" and s["start"] <= ts(e["ts"]) <= s["end"]]
        out = any(a.get("alertname") == "ShopDownFromCustomer" for e in ps for a in e.get("alerts") or [])
        return len(ps), out
    found = [s for s in ss if s.get("alerts") == "found"]
    yours = [s for s in ss if s.get("alerts") == "yours" and any(f["start"] < s["start"] for f in found)]
    if not found:
        return no("no shift played with the configuration as found (oncall-alerts use found, then a run)")
    if not yours:
        return no("no shift played with your configuration after it (oncall-alerts use yours, then a run)")
    y = yours[-1]
    f = max((s for s in found if s["start"] < y["start"]), key=lambda s: s["start"])
    (fp, _), (yp, yout) = count(f), count(y)
    if not yout:
        return no(f"{y['shift']}: the real outage paged nobody: tuning silenced it")
    if yp * 2 > fp:
        return no(f"{y['shift']} paged {yp} times, {f['shift']} {fp}: tuning should at least halve the pages")
    ok(f"{f['shift']} (found) {fp} pages, {y['shift']} (yours) {yp}, and the outage still paged")


if __name__ == "__main__":
    fn = {"route": route, "tests": tests, "ticket": ticket, "paged": paged, "escalation": escalation,
          "escalated": escalated, "acked": acked, "handover": handover, "tuned": tuned, "shifts": shifts}
    a = sys.argv[1:]
    if not a or a[0] not in fn:
        print(__doc__)
        sys.exit(2)
    try:
        fn[a[0]]()
    except Exception as e:   # a missing file or a service still starting: not yet, with why
        no(f"{type(e).__name__}: {e}")
EOF_ONCALL_CHECK
chmod 755 /etc/oncall/files/oncall-check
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
F=/etc/oncall/files
mkdir -p /etc/prometheus/rules /var/lib/prometheus /etc/alertmanager /var/lib/alertmanager /etc/pyite-pager \
         /etc/ntfy /var/lib/ntfy /var/lib/oncall /root/oncall
for t in oncall-clock oncall-alerts oncall-shift oncall-ticket oncall-check oncall-routes-test; do install -m 755 $F/$t /usr/local/bin/$t; done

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

# The lab clock: a lab day starts at the next full minute (oncall-clock reset); once Alertmanager answers
( for i in $(seq 60); do curl --max-time 20 --retry 3 -sf http://127.0.0.1:9093/-/ready >/dev/null && break; sleep 1; done
  [ -f /var/lib/oncall/clock.json ] || oncall-clock reset ) >/var/log/oncall-clock.log 2>&1 &
true
