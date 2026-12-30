#!/bin/sh
# mon: Copperleaf's monitoring server on the ops LAN (192.168.0.12), as the on-call team left it after the incident.
#   Prometheus    scrapes ops-probe on cust1 and cust2 every second; alert ShopDownFromCustomer per customer
#   Alertmanager  groups the alerts and sends them to the pager; its log (debug level) records every notification
#   pyite-pager   turns a notification into a page for whoever is on call, escalates, takes acknowledgements;
#                 every event goes to /var/log/pyite-pager.jsonl
#   ntfy          where the pages land (http://mon:2586/page-you)
#   rsyslog       collects the routers' syslog (UDP 514) into /var/log/routers/<router>.log, lines kept as sent
#   Loki          keeps those router logs (Grafana Alloy ships them, labels job="routers" and host); logcli queries it
# Every program runs in the background (busybox setsid, then &). Every program here logs in UTC, the routers' lines excepted: they keep the router's own local time.
ip addr add 192.168.0.12/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip route del default dev eth0 2>/dev/null
mkdir -p /etc/prometheus/rules /var/lib/prometheus /etc/alertmanager /var/lib/alertmanager /etc/pyite-pager \
         /etc/ntfy /var/lib/ntfy /var/log/routers /etc/loki /var/lib/loki

# --- Prometheus
cat > /etc/prometheus/prometheus.yml <<'YML'
global: {scrape_interval: 1s, evaluation_interval: 1s}
rule_files: [/etc/prometheus/rules/*.yml]
alerting:
  alertmanagers: [{static_configs: [{targets: ["127.0.0.1:9093"]}]}]
scrape_configs:
  - job_name: ops-probe
    static_configs:
      - {targets: ["192.168.0.41:9115"], labels: {customer: cust1}}
      - {targets: ["192.168.0.42:9115"], labels: {customer: cust2}}
YML
cat > /etc/prometheus/rules/shop.yml <<'YML'
groups:
  - name: shop
    rules:
      # the shop is down for a customer when neither web1 nor web2 answers it (ops-probe's "any" target "shop")
      - alert: ShopDownFromCustomer
        expr: ops_probe_success{target="shop"} == 0
        for: 30s
        labels: {severity: critical}
        annotations: {summary: "The shop does not answer from {{ $labels.customer }}"}
YML
pgrep -x prometheus >/dev/null || setsid sh -c 'exec prometheus --config.file=/etc/prometheus/prometheus.yml \
  --storage.tsdb.path=/var/lib/prometheus --storage.tsdb.retention.time=2d --web.listen-address=0.0.0.0:9090 \
  >>/var/log/prometheus.log 2>&1' &

# --- Alertmanager: one group per customer, sent to the pager. --log.level=debug makes it log every notification
# it sends ("Notify success"), with the time in UTC: the notification log pm-review-timeline reads.
cat > /etc/alertmanager/alertmanager.yml <<'YML'
route:
  receiver: pager
  group_by: [alertname, customer]
  group_wait: 10s
  group_interval: 1m
  repeat_interval: 4h
receivers:
  - name: pager
    webhook_configs: [{url: "http://127.0.0.1:9095/alertmanager", send_resolved: true}]
YML
pgrep -x alertmanager >/dev/null || setsid sh -c 'exec alertmanager --config.file=/etc/alertmanager/alertmanager.yml \
  --storage.path=/var/lib/alertmanager --web.listen-address=0.0.0.0:9093 --cluster.listen-address= --log.level=debug \
  >>/var/log/alertmanager.log 2>&1' &

# --- ntfy and the pager (itops-components.md §2, §3)
cp /etc/ntfy/server.yml.pyite /etc/ntfy/server.yml 2>/dev/null
pgrep -x ntfy >/dev/null || setsid sh -c 'exec ntfy serve -c /etc/ntfy/server.yml >>/var/log/ntfy.out 2>&1' &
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
  cycle: {minutes: 1440, people: [you], anchor: "00:00"}   # you are on call all day; jo, then lee, if you don't answer
escalation:
  - {after: 120, to: jo}
  - {after: 240, to: lee}
severity: {critical: 5, warning: 3, info: 2}
notify_resolved: true
YML
pgrep -f 'pyite-pager serve' >/dev/null || setsid sh -c 'exec pyite-pager serve -c /etc/pyite-pager/pager.yaml >>/var/log/pyite-pager.log 2>&1' &

# --- rsyslog: the routers' syslog, each line exactly as the router sent it (its own local time stamp, no zone)
cat > /etc/rsyslog.conf <<'CONF'
# rsyslog 8.2610 drops its Linux capabilities at start through libcap-ng; the VM's AppArmor profile for rsyslogd
# refuses that in a lab container and rsyslogd exits (Gitea #2791), so it keeps the container's set
global(libcapng.enable="off")
module(load="imudp")
input(type="imudp" port="514" ruleset="routers")
template(name="Raw" type="string" string="%rawmsg-after-pri%\n")
template(name="RouterFile" type="string" string="/var/log/routers/%hostname%.log")
ruleset(name="routers") { action(type="omfile" dynaFile="RouterFile" template="Raw") }
CONF
pgrep -x rsyslogd >/dev/null || { rm -f /var/run/rsyslogd.pid; rsyslogd; }

# --- Loki and Grafana Alloy (Loki's analytics and Alloy's usage reporting off: nothing leaves the lab)
cat > /etc/loki/loki.yaml <<'YML'
auth_enabled: false
server: {http_listen_port: 3100, grpc_listen_port: 9096, log_level: warn}
common:
  instance_addr: 127.0.0.1
  path_prefix: /var/lib/loki
  storage: {filesystem: {chunks_directory: /var/lib/loki/chunks, rules_directory: /var/lib/loki/rules}}
  replication_factor: 1
  ring: {kvstore: {store: inmemory}}
schema_config:
  configs:
    - {from: 2024-01-01, store: tsdb, object_store: filesystem, schema: v13, index: {prefix: index_, period: 24h}}
analytics: {reporting_enabled: false}
YML
pgrep -x loki >/dev/null || setsid sh -c 'exec loki -config.file=/etc/loki/loki.yaml >>/var/log/loki.log 2>&1' &
mkdir -p /etc/alloy /var/lib/alloy
cat > /etc/alloy/config.alloy <<'ALLOY'
// Grafana Alloy on mon: tail each router's log file (rsyslog writes them) and push the lines to Loki,
// labeled job="routers" and host. Alloy keeps how far it has read each file under /var/lib/alloy.
loki.source.file "router_logs" {
  targets = [
    {__path__ = "/var/log/routers/edge1.log", job = "routers", host = "edge1"},
    {__path__ = "/var/log/routers/edge2.log", job = "routers", host = "edge2"},
    {__path__ = "/var/log/routers/core1.log", job = "routers", host = "core1"},
    {__path__ = "/var/log/routers/core2.log", job = "routers", host = "core2"},
  ]
  // A router's file appears only with its first syslog line: look for the files again every 10 s.
  file_match {
    enabled = true
  }
  forward_to = [loki.write.mon_loki.receiver]
}

loki.write "mon_loki" {
  endpoint {
    url = "http://127.0.0.1:3100/loki/api/v1/push"
  }
}
ALLOY
pgrep -x alloy >/dev/null || setsid sh -c 'exec alloy run --disable-reporting --server.http.listen-addr=127.0.0.1:12345 --storage.path=/var/lib/alloy /etc/alloy/config.alloy >>/var/log/alloy.log 2>&1' &
true

# pm-check: the series' checks (they read the records above and Gitea's API)
cat > /usr/local/bin/pm-check <<'EOF_PMCHECK'
#!/usr/bin/env python3
"""pm-check: the checks of pm-troubleshooting (and the pm-review series' own), run on mon (ops-postmortem). They read the records, never the replay's notes.

  pm-check write                   the postmortem passes pm-lint, and its Trigger names CHG-1014
  pm-check actions                 three or more action issues, each assigned, due, with a kind and the postmortem
  pm-check checks [LIST,...]       checks/change-checks.yaml on main probes from cust1 in all three lists (or these)
  pm-check problem                 a problem issue links the three earlier incidents, has a known error and a
                                   workaround runbook in netops/network that passes rb-lint
  pm-check impact                  (pm-troubleshooting, ticket 1)
  pm-check followed                (pm-troubleshooting, ticket 2)
  pm-check tracker                 (pm-troubleshooting, ticket 3)

Sources: Gitea's API (netops/ops, netops/network), Loki (edge1's lines), Prometheus (cust1's shop probe),
Alertmanager's log (/var/log/alertmanager.log) and the pager's log (/var/log/pyite-pager.jsonl).
"""
import base64
import datetime as dt
import json
import pathlib
import re
import subprocess
import sys
import urllib.parse
import urllib.request

GITEA = "http://192.168.0.11:3000/api/v1"
AUTH = "Basic " + base64.b64encode(b"admin:Admin-lab-pw1").decode()   # the lab's test admin account
UTC = dt.timezone.utc
TOL = 5   # seconds: a time within this of its source passes
KEYS = ["merged", "deployed", "impact-start", "alert", "page", "ack", "declared", "mitigated", "impact-end", "resolved"]


def get(url, auth=True):
    req = urllib.request.Request(url, headers={"Authorization": AUTH} if auth else {})
    with urllib.request.urlopen(req, timeout=15) as r:
        return json.loads(r.read().decode())


def gitea(path):
    return get(GITEA + path)


def file_at(repo, path, ref="main"):
    try:
        f = gitea(f"/repos/{repo}/contents/{urllib.parse.quote(path)}?ref={ref}")
    except Exception:
        return None
    return base64.b64decode(f["content"]).decode()


def seeded(repo, path):
    """A file as the team first committed it (the oldest commit that touches it), saved under /tmp."""
    cs = gitea(f"/repos/{repo}/commits?sha=main&path={urllib.parse.quote(path)}&limit=50&stat=false&files=false")
    out = pathlib.Path("/tmp") / ("pm-" + path.replace("/", "-"))
    out.write_text(file_at(repo, path, cs[-1]["sha"]))
    return str(out)


def ts(s):
    s = s.replace("Z", "+00:00")
    t = dt.datetime.fromisoformat(s)
    return t.astimezone(UTC)


def issues(label, state="all"):
    return gitea(f"/repos/netops/ops/issues?type=issues&state={state}&labels={label}&limit=50")


def truth():
    """Each key's time as its own source records it."""
    t = {}
    commits = gitea("/repos/netops/network/commits?sha=main&limit=50&stat=false&files=false")
    merge = next(c for c in commits if c["commit"]["message"].startswith("Merge pull request 'CHG-1014"))
    t["merged"] = ts(merge["commit"]["committer"]["date"])
    revert = next((c for c in commits if c["commit"]["message"].startswith("Merge pull request 'Revert CHG-1014")), None)
    # edge1's netapply lines in Loki: "applied commit <sha10>"
    q = urllib.parse.urlencode({"query": '{job="routers", host="edge1"} |= "applied commit"', "limit": 100,
                                "start": str(int((t["merged"] - dt.timedelta(hours=1)).timestamp() * 1e9)),
                                "direction": "forward"})
    lines = []
    for s in get("http://127.0.0.1:3100/loki/api/v1/query_range?" + q, auth=False)["data"]["result"]:
        for v in s["values"]:
            lines.append((dt.datetime.fromtimestamp(int(v[0]) / 1e9, UTC), v[1]))
    lines.sort()
    dep = next(x for x in lines if f"applied commit {merge['sha'][:10]}" in x[1])
    t["deployed"] = dep[0]
    if revert:
        mit = next((x for x in lines if f"applied commit {revert['sha'][:10]}" in x[1]), None)
        if mit:
            t["mitigated"] = mit[0]
    # cust1's shop probe in Prometheus, one sample a second
    q = urllib.parse.urlencode({"query": 'ops_probe_success{target="shop",customer="cust1"}',
                                "start": t["deployed"].timestamp() - 5, "end": dt.datetime.now(UTC).timestamp(), "step": 1})
    vals = get("http://127.0.0.1:9090/api/v1/query_range?" + q, auth=False)["data"]["result"][0]["values"]
    down = next((float(a) for a, v in vals if v == "0"), None)
    if down:
        t["impact-start"] = dt.datetime.fromtimestamp(down, UTC)
        up = next((float(a) for a, v in vals if v == "1" and float(a) > down + 5), None)
        if up:
            t["impact-end"] = dt.datetime.fromtimestamp(up, UTC)
    # Alertmanager's log: the first notification sent to the pager after the deploy
    for line in pathlib.Path("/var/log/alertmanager.log").read_text().splitlines():
        if 'msg="Notify success"' in line and "receiver=pager" in line:
            # Alertmanager 0.35 logs time=, 0.27 logged ts=; either one, but not the ts= inside attempts= (#2810)
            m = re.search(r"(?:^|\s)(?:time|ts)=(\S+)", line)
            at = ts(m.group(1))
            if at > t["deployed"]:
                t["alert"] = at
                break
    # the pager's log: the first page sent for ShopDownFromCustomer, and its acknowledgement
    page = None
    for line in pathlib.Path("/var/log/pyite-pager.jsonl").read_text().splitlines():
        e = json.loads(line)
        if e["event"] == "page" and page is None and any(a.get("alertname") == "ShopDownFromCustomer" for a in e["alerts"]):
            page = e["page"]
        if page and e.get("page") == page:
            if e["event"] == "send" and e.get("step") == 0 and e.get("kind", "page") == "page" and "page" not in t:
                t["page"] = ts(e["ts"])
            if e["event"] == "ack" and "ack" not in t:
                t["ack"] = ts(e["ts"])
    inc = [i for i in issues("incident") if i["title"].startswith("Shop down for customers behind isp1")]
    if inc:
        first = min(inc, key=lambda i: i["number"])   # CHG-1014's incident, the first one with this title
        t["declared"] = ts(first["created_at"])
        if first.get("closed_at"):
            t["resolved"] = ts(first["closed_at"])
    return t


def table(text):
    rows = {}
    for line in text.splitlines():
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cells) >= 4 and cells[0] in KEYS:
            rows[cells[0]] = cells
    return rows


def section(text, name):
    m = re.search(rf"^## {re.escape(name)}\s*$(.*?)(?=^## |\Z)", text, re.M | re.S | re.I)
    return re.sub(r"<!--.*?-->", "", m.group(1), flags=re.S).strip() if m else ""


def main(argv):
    what = argv[0] if argv else ""
    if what == "write":
        text = file_at("netops/ops", "postmortems/CHG-1014.md")
        if text is None:
            return print("not yet: no postmortems/CHG-1014.md on main")
        p = pathlib.Path("/tmp/pm-check.md")
        p.write_text(text)
        r = subprocess.run(["python3", seeded("netops/ops", "tools/pm-lint.py"), str(p)], capture_output=True, text=True)
        trig = section(text, "Trigger")
        if r.returncode != 0:
            print("not yet: pm-lint finds problems:\n" + r.stdout.replace(str(p), "CHG-1014.md").strip())
        elif "CHG-1014" not in trig:
            print("not yet: the Trigger section doesn't name the change (CHG-1014)")
        else:
            print("correct: pm-lint passes and the trigger is CHG-1014")
    elif what == "actions":
        pm = [i for i in issues("postmortem") if "CHG-1014" in i["title"]]
        if not pm:
            return print("not yet: no postmortem issue")
        ref = f"#{pm[0]['number']}"
        acts = [i for i in issues("action") if re.search(rf"{ref}\b", i.get("body") or "")]
        bad, kinds = [], set()
        for i in acts:
            k = [l["name"] for l in i["labels"] if l["name"].startswith("kind:")]
            kinds.update(k)
            miss = [w for w, ok in (("an assignee", i.get("assignees")), ("a due date", i.get("due_date")), ("a kind: label", k)) if not ok]
            if miss:
                bad.append(f"#{i['number']} has no {' or '.join(miss)}")
        if len(acts) < 3:
            print(f"not yet: {len(acts)} action issues mention the postmortem {ref} (label action), at least 3")
        elif bad:
            print("not yet: " + "; ".join(bad))
        elif len(kinds) < 2:
            print("not yet: every action has the same kind; a review needs more than one kind of action")
        else:
            print(f"correct: {len(acts)} actions linked to {ref}, kinds {', '.join(sorted(kinds))}")
    elif what == "checks":
        import yaml  # PyYAML is in pyite/host
        c = yaml.safe_load(file_at("netops/network", "checks/change-checks.yaml") or "{}")
        want = argv[1].split(",") if len(argv) > 1 else ["precheck", "postcheck", "rollback_trigger"]
        miss = [s for s in want if "cust1" not in (c.get(s) or {}).get("probes", [])]
        print(f"correct: cust1 is in {', '.join(want)}" if not miss
              else "not yet: the change checks on main don't cover every customer they should")
    elif what == "impact":
        # ticket 1: the impact rows agree with cust1's shop probe and name it as their source, and the Impact
        # section's minutes match. The messages never print a source's time: finding it is the ticket.
        text = file_at("netops/ops", "postmortems/CHG-1014.md") or ""
        t, rows = truth(), table(text)
        fmt, off = [], False
        for k in ("impact-start", "impact-end"):
            try:
                got = dt.datetime.strptime(rows[k][1], "%Y-%m-%d %H:%M:%S").replace(tzinfo=UTC)
                if abs((got - t[k]).total_seconds()) > TOL or "prometheus" not in rows[k][3].lower():
                    off = True
            except (KeyError, IndexError, ValueError):
                fmt.append(f"{k}: no YYYY-MM-DD HH:MM:SS time in the timeline")
        real = (t["impact-end"] - t["impact-start"]).total_seconds() / 60
        m = re.search(r"(\d+(?:\.\d+)?) minutes", section(text, "Impact"))
        if not m:
            fmt.append("the Impact section gives no duration in minutes")
        elif abs(float(m.group(1)) - real) > 0.15:
            off = True
        if fmt:
            print("not yet: " + "; ".join(fmt))
        elif off:
            print("not yet: the postmortem's impact (its rows, the records they name, or the minutes in Impact) is not "
                  "what cust1's customers saw")
        else:
            print(f"correct: the impact is what cust1's customers saw, {real:.1f} minutes, read from Prometheus")
    elif what == "followed":
        # pm-troubleshooting, ticket 2: the action about cust1's checks is closed by a merged change to the checks
        acts = [i for i in issues("action") if "cust1" in i["title"] and "check" in i["title"].lower()]
        if not acts:
            return print("not yet: no action issue about cust1 and the change checks")
        a = acts[0]
        text = (a.get("body") or "") + "\n".join(c["body"] for c in gitea(f"/repos/netops/ops/issues/{a['number']}/comments"))
        prs = set(re.findall(r"netops/network(?:#|/pulls/)(\d+)", text))
        done = [n for n in prs if gitea(f"/repos/netops/network/pulls/{n}").get("merged") and any(
            f["filename"] == "checks/change-checks.yaml" for f in gitea(f"/repos/netops/network/pulls/{n}/files"))]
        if a["state"] != "closed":
            print(f"not yet: action #{a['number']} is open; close it when the change that does it is merged")
        elif not done:
            print("not yet: the postmortem's action for this isn't closed by a merged netops/network pull request "
                  "that does its work (named on the issue as netops/network#<n>)")
        else:
            print(f"correct: action #{a['number']} is closed by netops/network#{done[0]}, which changes the checks")
    elif what == "tracker":
        # ticket 3: tracker.yaml on netops/ops main selects every open action, by the label actions carry (action),
        # so relabeling the issues to suit an old filter doesn't pass
        import yaml
        conf = yaml.safe_load(file_at("netops/ops", "tracker.yaml") or "{}") or {}
        want = conf.get("labels") or []
        shown = {i["number"] for l in want for i in issues(l, "open")}
        need = {i["number"] for i in issues("action", "open")}
        if not need:
            print("not yet: no open action issues at all; the tracker has nothing to show")
        elif need - shown:
            print("not yet: the action tracker doesn't list every open action")
        elif "action" not in want:
            print("not yet: the open actions show only through an old label; fix the report's filter, where the team "
                  "keeps it, not the issues")
        else:
            print(f"correct: the tracker lists all {len(need)} open actions")
    elif what == "problem":
        old = [i["number"] for i in sorted(issues("incident"), key=lambda i: i["number"])][:3]
        probs = issues("problem")
        if not probs:
            return print("not yet: no issue with the label problem")
        p = probs[0]
        body = p.get("body") or ""
        miss = [f"#{n}" for n in old if not re.search(rf"#{n}\b", body)]
        labels = [l["name"] for l in p["labels"]]
        rb = re.search(r"runbooks/[\w.-]+\.md", section(body, "Workaround"))
        if miss:
            return print(f"not yet: problem #{p['number']} doesn't link {', '.join(miss)}")
        if "known-error" not in labels or not section(body, "Known error"):
            return print(f"not yet: problem #{p['number']} needs the label known-error and a '## Known error' section")
        if not rb:
            return print("not yet: the '## Workaround' section names no runbooks/<file>.md")
        text = file_at("netops/network", rb.group(0))
        if text is None:
            return print(f"not yet: {rb.group(0)} is not on netops/network main")
        f = pathlib.Path("/tmp/pm-rb.md")
        f.write_text(text)
        r = subprocess.run(["python3", seeded("netops/network", "tools/rb-lint.py"), str(f)], capture_output=True, text=True)
        print(f"correct: problem #{p['number']} links {', '.join('#%d' % n for n in old)}; {rb.group(0)} passes rb-lint"
              if r.returncode == 0 else "not yet: rb-lint finds problems:\n" + r.stdout.replace(str(f), rb.group(0)).strip())
    else:
        print(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
EOF_PMCHECK
chmod 755 /usr/local/bin/pm-check

# ---------------------------------------------------------------- pm-troubleshooting: the review, held
# The tickets start after the review of CHG-1014. This writes the state the review left (the postmortem on main, the
# meeting's actions) once, when the replay has opened the postmortem issue, then says "Review held" on it; the
# replay waits for that before CHG-1019. Written root-only, run once, and removed when it is done.
[ -e /var/lib/pm-tshoot/done ] || {
cat > /usr/local/bin/pm-tshoot-seed <<'EOF_TSEED'
#!/usr/bin/env python3
import base64, datetime as dt, importlib.machinery, json, pathlib, re, time, urllib.request

pc = importlib.machinery.SourceFileLoader("pm_check", "/usr/local/bin/pm-check").load_module()
G = "http://192.168.0.11:3000/api/v1/repos/netops/ops"
DONE = pathlib.Path("/var/lib/pm-tshoot/done")


def req(method, path, user, body=None):
    auth = "Basic " + base64.b64encode(f"{user}:{user}-lab-pw1".encode()).decode()   # the lab's test accounts
    r = urllib.request.Request(G + path, method=method, data=json.dumps(body).encode() if body is not None else None,
                               headers={"Authorization": auth, "Content-Type": "application/json"})
    with urllib.request.urlopen(r, timeout=15) as f:
        return json.loads(f.read().decode() or "null")


def main():
    if DONE.exists():
        return
    for _ in range(400):   # about 20 minutes at most
        try:
            pm = req("GET", "/issues?type=issues&state=all&labels=postmortem", "lee")
            if pm:
                t = pc.truth()
                if all(k in t for k in pc.KEYS):
                    break
        except Exception as e:
            print("waiting:", e)
        time.sleep(3)
    else:
        raise SystemExit("mon: gave up waiting for the lab (the replay or the seed) after the loop's limit; see its log")
    pm = pm[0]["number"]
    inc = min(i["number"] for i in req("GET", "/issues?type=issues&state=all&labels=incident", "lee")
              if i["title"].startswith("Shop down for customers behind isp1"))
    hms = lambda k: t[k].strftime("%Y-%m-%d %H:%M:%S")
    mins = lambda a, b: round((t[b] - t[a]).total_seconds() / 60, 1)
    src = {"merged": "Git history: the merge commit of netops/network#1 (git log --format=%cI)",
           "deployed": "Loki: edge1's netapply line 'applied commit' (edge1's local time, UTC-6)",
           "impact-start": "the pager's log on mon: send, step 0",
           "alert": "Alertmanager's log on mon: Notify success, receiver pager",
           "page": "the pager's log on mon: send, step 0",
           "ack": "the pager's log on mon: ack",
           "declared": "Gitea: the incident issue's created_at",
           "mitigated": "Loki: edge1's 'applied commit' of the revert",
           "impact-end": "Prometheus: cust1's shop probe, first 1 after the revert",
           "resolved": "Gitea: the incident issue's closed_at"}
    when = dict((k, hms(k)) for k in pc.KEYS)
    when["impact-start"] = hms("page")
    text = base64.b64decode(req("GET", "/contents/postmortems/TEMPLATE.md", "lee")["content"]).decode()
    out = []
    for line in text.splitlines():
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cells) >= 4 and cells[0] in pc.KEYS:
            line = f"| {cells[0]} | {when[cells[0]]} | {cells[2]} | {src[cells[0]]} |"
        out.append(line)
    text = "\n".join(out) + "\n"
    dur = mins("page", "impact-end")
    S = {
     "Summary": f"CHG-1014 added a discard route on edge1 for 203.0.113.0/24, isp1's customer network, where one "
                f"scanner's address (a /32) was meant. For {dur} minutes customers behind isp1 could not load the shop; "
                f"customers behind isp2 saw nothing. Reverting the change brought them back.",
     "Impact": f"Customers behind isp1 (cust1's probes) could not load the shop from {when['impact-start'][11:]} to "
               f"{when['impact-end'][11:]} UTC, {dur} minutes. cust2 (behind isp2) answered throughout.",
     "Trigger": "The deploy of CHG-1014 (netops/network#1) to edge1: `ip route 203.0.113.0/24 blackhole`.",
     "Detection": "The alert ShopDownFromCustomer for cust1 paged the on-call engineer. None of the change's own "
                  "checks noticed.",
     "Resolution": "We reverted CHG-1014 through the normal path (pull request, deploy) as soon as the route was "
                   "found; cust1 recovered seconds after the revert was applied.",
     "Contributing factors":
         "- No pre-check or post-check probed from isp1's customers: both used cust2 only, and passed. (timeline: deployed)\n"
         "- The rollback trigger watched cust2's probe only, so it stayed quiet while cust1 failed. (timeline: impact-start)\n"
         "- The review showed a one-line static route; nothing compares a prefix with what the change says it does. "
         "(timeline: merged)",
     "What went well": "- The alert on cust1's probe paged without anyone reporting it.\n"
                       "- The revert path was the normal one and needed no new access.",
     "What went wrong": "- No check covered isp1's customers, so the change looked healthy to every check.\n"
                        "- The review had no way to compare the prefix with the change's intent.",
     "Where we got lucky": "- It happened to a customer probe we already had.\n- The change was the only one in the window.",
     "Action items": "Tracked as issues with the label `action`, linked below.",
    }
    for name, body in S.items():
        text = re.sub(rf"(^## {re.escape(name)}\s*\n)(.*?)(?=^## |\Z)", lambda m: m.group(1) + "\n" + body + "\n\n",
                      text, count=1, flags=re.M | re.S)
    text = re.sub(r"<!--.*?-->\n?", "", text, flags=re.S)
    text = text.replace("# Postmortem: <what users saw> (<CHG or incident id>)",
                        "# Postmortem: the shop down for customers behind isp1 (CHG-1014)")
    text = text.replace("**Incident:** netops/ops#<n>  **Postmortem issue:** netops/ops#<n>  **Owner:** <name>  **Status:** draft",
                        f"**Incident:** netops/ops#{inc}  **Postmortem issue:** netops/ops#{pm}  **Owner:** lee  **Status:** reviewed")
    text = re.sub(r"\n{3,}", "\n\n", text)
    req("POST", "/contents/postmortems/CHG-1014.md", "lee", {"content": base64.b64encode(text.encode()).decode(),
        "branch": "main", "message": f"postmortems/CHG-1014: the review of netops/ops#{inc}, as agreed in the meeting"})
    lid = {l["name"]: l["id"] for l in req("GET", "/labels?limit=50", "lee")}
    due = (dt.date.today() + dt.timedelta(days=14)).isoformat() + "T23:59:00Z"
    acts = []
    for title, kind, who, body in [
        ("Probe from cust1 in the change checks' pre-check and post-check", "kind:detect", "sam",
         "In `checks/change-checks.yaml` on netops/network, add cust1 to `precheck` and `postcheck`, so a change that "
         "breaks isp1's customers fails its own checks. Done when a deploy that drops cust1 fails its post-check."),
        ("The rollback trigger watches cust1's probe too", "kind:mitigate", "you",
         "Add cust1 to `rollback_trigger` in `checks/change-checks.yaml`, so a change that breaks isp1's customers is "
         "put back by the deploy itself. Done when a rehearsal of CHG-1014 rolls itself back."),
        ("Review: compare a static route's prefix with the change request", "kind:process", "lee",
         "Add a line to the review checklist: the prefix and its length in the diff match the change request.")]:
        a = req("POST", "/issues", "lee", {"title": title, "assignees": [who], "due_date": due,
            "labels": [lid["action"], lid[kind]], "body": f"From the postmortem #{pm} of netops/ops#{inc}. {body}"})
        acts.append(a["number"])
    req("POST", f"/issues/{acts[0]}/comments", "sam", {"body": "Done."})
    req("PATCH", f"/issues/{acts[0]}", "sam", {"state": "closed"})
    req("POST", f"/issues/{pm}/comments", "lee", {"body": f"Review held with sam, jo, priya and you. "
        f"`postmortems/CHG-1014.md` is on main. Actions: " + ", ".join(f"#{a}" for a in acts) + "."})
    DONE.parent.mkdir(parents=True, exist_ok=True)
    DONE.write_text(dt.datetime.now(dt.timezone.utc).isoformat() + "\n")
    print("review held: postmortem written, actions", acts)
    pathlib.Path(__file__).unlink(missing_ok=True)


main()
EOF_TSEED
chmod 700 /usr/local/bin/pm-tshoot-seed
pgrep -f pm-tshoot-seed >/dev/null || \
  setsid sh -c 'exec python3 /usr/local/bin/pm-tshoot-seed >>/var/log/pm-tshoot-seed.log 2>&1' &
}
