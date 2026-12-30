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
"""pm-check: the checks of the pm-review series and pm-troubleshooting, run on mon (ops-postmortem). They read the records, never the replay's notes.

  pm-check timeline KEY[,KEY...]   each key's time in postmortems/CHG-1014.md matches its own source
  pm-check sources                 print each key's time as its source holds it (for the workbook's solution)
  pm-check metrics                 the postmortem's '## Incident metrics' gives time to detect, declare and mitigate,
                                   each measured from impact-start, as the records give them
  pm-check trend                   every incident in netops/ops has one path: label, and each matches its records
  pm-check write                   the postmortem passes pm-lint, and its Trigger names CHG-1014
  pm-check actions                 three or more action issues, each assigned, due, with a kind and the postmortem
  pm-check checks [LIST,...]       checks/change-checks.yaml on main probes from cust1 in all three lists (or these)
  pm-check problem                 a problem issue links the three earlier incidents, has a known error and a
                                   workaround runbook in netops/network that passes rb-lint
  pm-check impact                  (pm-troubleshooting) the impact rows and the Impact duration match cust1's probes
  pm-check followed                (pm-troubleshooting) the cust1 checks action is closed by a merged checks change
  pm-check tracker                 (pm-troubleshooting) tracker.yaml on netops/ops main selects every open action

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


def check_timeline(keys):
    text = file_at("netops/ops", "postmortems/CHG-1014.md")
    if text is None:
        print("not yet: no postmortems/CHG-1014.md on netops/ops main (copy the template, fill it in, push)")
        return
    rows, t, bad = table(text), truth(), []
    for k in keys:
        if k not in t:
            bad.append(f"{k}: its source has no record yet")
            continue
        cells = rows.get(k)
        if not cells or not cells[1]:
            bad.append(f"{k}: no time in the timeline")
            continue
        try:
            got = dt.datetime.strptime(cells[1], "%Y-%m-%d %H:%M:%S").replace(tzinfo=UTC)
        except ValueError:
            bad.append(f"{k}: '{cells[1]}' is not YYYY-MM-DD HH:MM:SS")
            continue
        off = (got - t[k]).total_seconds()
        if abs(off) > TOL:
            h = abs(off) % 3600
            hint = " (a whole number of hours off: a time zone?)" if abs(off) > 3000 and (h < 2 * TOL or h > 3600 - 2 * TOL) else ""
            bad.append(f"{k}: {cells[1]} is {off:+.0f} s from its source{hint}")
        elif not cells[3]:
            bad.append(f"{k}: the time matches, but no source is named")
    print("correct: " + ", ".join(keys) if not bad else "not yet: " + "; ".join(bad))


METRICS = {"detect": "page", "declare": "declared", "mitigate": "mitigated"}   # each measured from impact-start
PATHS = {"Checkout hangs for some customers": "isp2", "edge2's BGP session to isp2 flaps every few minutes": "isp2",
         "Product images missing for some customers": "isp2", "Shop down for customers behind isp1": "isp1"}


def check_metrics():
    text = file_at("netops/ops", "postmortems/CHG-1014.md")
    sec = section(text or "", "Incident metrics")
    if not sec:
        return print("not yet: postmortems/CHG-1014.md on main has no '## Incident metrics' section")
    t, bad = truth(), []
    for name, key in METRICS.items():
        m = re.search(rf"time to {name}:\s*(\d+)\s*s\b", sec, re.I)
        if not m:
            bad.append(f"no line 'time to {name}: <seconds> s'")
            continue
        real = (t[key] - t["impact-start"]).total_seconds()
        if abs(int(m.group(1)) - real) > 2 * TOL:
            bad.append(f"time to {name}: {m.group(1)} s is not what the records give from impact-start to {key}")
    print("correct: time to detect, declare and mitigate match the records" if not bad else "not yet: " + "; ".join(bad))


def check_trend():
    inc = issues("incident")
    if not inc:
        return print("not yet: no incident issues")
    bad, count = [], {}
    for i in sorted(inc, key=lambda i: i["number"]):
        paths = [l["name"] for l in i["labels"] if l["name"].startswith("path:")]
        if len(paths) != 1:
            bad.append(f"#{i['number']} has {len(paths)} path: labels, one wanted")
            continue
        count[paths[0]] = count.get(paths[0], 0) + 1
        want = next((v for k, v in PATHS.items() if i["title"].startswith(k)), None)
        if want and paths[0] != "path:" + want:
            bad.append(f"#{i['number']}'s {paths[0]} is not the path its records show")
    print("correct: every incident has its path label; " + ", ".join(f"{k} {v}" for k, v in sorted(count.items()))
          if not bad else "not yet: " + "; ".join(bad))


def main(argv):
    what = argv[0] if argv else ""
    if what == "timeline":
        check_timeline(argv[1].split(","))
    elif what == "sources":
        for k, v in sorted(truth().items(), key=lambda kv: kv[1]):
            print(f"{k:13} {v.strftime('%Y-%m-%d %H:%M:%S.%f')[:-3]}")
    elif what == "metrics":
        check_metrics()
    elif what == "trend":
        check_trend()
    elif what == "write":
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
              else "not yet: cust1 is missing from " + ", ".join(miss) + " in checks/change-checks.yaml on main")
    elif what == "impact":
        # pm-troubleshooting, ticket 1: the impact rows and the Impact section's duration, from cust1's probes
        text = file_at("netops/ops", "postmortems/CHG-1014.md") or ""
        t, rows = truth(), table(text)
        bad = []
        for k in ("impact-start", "impact-end"):
            try:
                got = dt.datetime.strptime(rows[k][1], "%Y-%m-%d %H:%M:%S").replace(tzinfo=UTC)
                off = (got - t[k]).total_seconds()
                if abs(off) > TOL:
                    bad.append(f"{k}: {rows[k][1]} is {off:+.0f} s from its source")
            except (KeyError, IndexError, ValueError):
                bad.append(f"{k}: no YYYY-MM-DD HH:MM:SS time in the timeline")
        real = (t["impact-end"] - t["impact-start"]).total_seconds() / 60
        m = re.search(r"(\d+(?:\.\d+)?) minutes", section(text, "Impact"))
        if not m:
            bad.append("the Impact section gives no duration in minutes")
        elif abs(float(m.group(1)) - real) > 0.15:
            bad.append(f"the Impact section says {m.group(1)} minutes; cust1's probes failed for {real:.1f}")
        print(f"correct: the impact runs from cust1's first failed probe to its first good one, {real:.1f} minutes"
              if not bad else "not yet: " + "; ".join(bad))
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
            print(f"not yet: action #{a['number']} is closed, but names no merged netops/network pull request that "
                  f"changes checks/change-checks.yaml (write it as netops/network#<n>)")
        else:
            print(f"correct: action #{a['number']} is closed by netops/network#{done[0]}, which changes the checks")
    elif what == "tracker":
        # pm-troubleshooting, ticket 3: tracker.yaml on netops/ops main selects every open action
        import yaml
        conf = yaml.safe_load(file_at("netops/ops", "tracker.yaml") or "{}") or {}
        want = conf.get("labels") or []
        shown = {i["number"] for l in want for i in issues(l, "open")}
        need = {i["number"] for i in issues("action", "open")}
        miss = sorted(need - shown)
        if not need:
            print("not yet: no open action issues at all; the tracker has nothing to show")
        elif miss:
            print("not yet: tracker.yaml selects labels " + ", ".join(want) + "; the open actions "
                  + ", ".join(f"#{n}" for n in miss) + " don't have any of them")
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
