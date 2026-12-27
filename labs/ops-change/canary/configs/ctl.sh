#!/bin/bash
# ctl: your workstation. Python with pynetbox, Git, curl, jq and OpenSSH are in the image (pyite/auto); this script
# gives ctl its address on the ops LAN, your SSH key for the routers, the NetBox and Gitea logins, the team's tools
# (chg, chg-check, chg-watch, pr, probe-history: configs/tools, bound at /opt/copperleaf/tools), loads Copperleaf's
# fixture into NetBox once it answers (nb-seed), and clones netops/network into /root/network.
ip addr add 192.168.0.10/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up   # the same MTU as sw1, or full-size packets are lost on the bridge
ip -6 route del default dev eth0 2>/dev/null

# The team's tools, your key and Copperleaf's NetBox fixture, written where the rest of this script expects them
# (/opt/copperleaf). Each is a file of its own in the team's tool folder; here they are written in full.
mkdir -p /opt/copperleaf/tools
cat > /opt/copperleaf/tools/chg <<'EOF_COPPERLEAF'
#!/bin/bash
# chg: the change requests in ops/tracker, from the command line, through Gitea's API (ctl, lab module ops-change).
# The web form (http://git:3000/ops/tracker/issues/new/choose) is the usual way in; this does the same calls.
#   chg list [all]            open change requests (all: closed ones too), with their labels
#   chg show N                one issue: title, labels, body and comments
#   chg comment N TEXT        add a comment (/go, /no-go REASON, /ready are the team's words for its decisions)
#   chg label N add|rm NAME   add or remove a label (chg:in-progress, chg:done, chg:rolled-back ...)
#   chg attach N FILE         attach a file to the issue (chg-check does this with its snapshots)
#   chg close N               close the issue
#   chg number CHG-ID         the issue number whose title starts with CHG-ID (e.g. chg number CHG-1001)
#   chg open TITLE BODYFILE [LABEL...]   open an issue as you (the web form writes the same Markdown body)
REPO=ops/tracker
API=http://git:3000/api/v1/repos/$REPO
T=$(cat ~/.config/gitea/token)
set -o pipefail   # `api ... | jq` fails when api does
# req METHOD URL [CURL-ARGS]: Gitea's reply on stdout. When Gitea refuses the call (HTTP 400 or more) or doesn't
# answer, the reply goes to stderr instead, with the HTTP code, and req returns 1.
req() {
  local m=$1 u=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -X "$m" "$u" "$@") && [ "$c" -lt 400 ]; then
    cat "$f"; rm -f "$f"; return 0
  fi
  echo "chg: $m ${u#"$API"}: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
api() { local m=$1 p=$2; shift 2; req "$m" "$API$p" -H "Content-Type: application/json" "$@"; }
label_id() { api GET "/labels?limit=100" | jq -r --arg n "$1" '.[] | select(.name == $n) | .id'; }
case $1 in
  list)
    st=open; [ "$2" = all ] && st=all
    api GET "/issues?type=issues&state=$st&labels=change&limit=50" |
      jq -r '.[] | "#\(.number) [\(.state)] \(.title)  {\([.labels[].name] | join(", "))}"' ;;
  show)
    api GET "/issues/$2" | jq -r '"#\(.number) [\(.state)] \(.title)\nby \(.user.login), \(.created_at)  labels: \([.labels[].name] | join(", "))\nattachments: \([.assets[]?.name] | join(", "))\n\n\(.body)\n"' || exit 1
    api GET "/issues/$2/comments" | jq -r '.[] | "--- \(.user.login), \(.created_at)\n\(.body)\n"' ;;
  comment)
    api POST "/issues/$2/comments" -d "$(jq -n --arg b "$3" '{body: $b}')" | jq -r '"comment \(.id) on #'"$2"'"' ;;
  label)
    id=$(label_id "$4") || exit 1; [ -n "$id" ] || { echo "no label $4 in $REPO"; exit 1; }
    if [ "$3" = add ]; then api POST "/issues/$2/labels" -d "{\"labels\": [$id]}" >/dev/null || exit 1
    else api DELETE "/issues/$2/labels/$id" >/dev/null || exit 1; fi
    api GET "/issues/$2" | jq -r '"#\(.number) labels: \([.labels[].name] | join(", "))"' ;;
  attach)
    req POST "$API/issues/$2/assets" -F "attachment=@$3" | jq -r '"attached \(.name) to #'"$2"' (\(.browser_download_url))"' ;;
  close)
    api PATCH "/issues/$2" -d '{"state": "closed"}' | jq -r '"#\(.number) is \(.state)"' ;;
  number)
    api GET "/issues?type=issues&state=all&limit=50" | jq -r --arg c "$2" '[.[] | select(.title | startswith($c))][0].number // empty' ;;
  open)
    ids=$(for l in "${@:4}"; do
            id=$(label_id "$l") || exit 1; [ -n "$id" ] || { echo "no label $l in $REPO" >&2; exit 1; }; echo "$id"
          done | paste -sd, -) || exit 1
    api POST /issues -d "$(jq -n --arg t "$2" --rawfile b "$3" --arg l "[$ids]" '{title: $t, body: $b, labels: ($l | fromjson)}')" |
      jq -r '"#\(.number) \(.title)"' ;;
  *)
    sed -n '3,12p' "$0"; exit 1 ;;
esac
EOF_COPPERLEAF
chmod 755 /opt/copperleaf/tools/chg
mkdir -p /opt/copperleaf/tools
cat > /opt/copperleaf/tools/chg-check <<'EOF_COPPERLEAF'
#!/opt/pyite/venv/bin/python3
"""chg-check: the change window's pre-check and post-check, the same script both times (ctl, lab module ops-change).

  chg-check pre CHG-ID      take a snapshot of the network now, save it as ~/changes/CHG-ID/pre.json, attach it to
                            the change request and comment a summary on it
  chg-check post CHG-ID     the same, as post.json, then compare it with pre.json
  chg-check diff CHG-ID     compare pre.json and post.json again (exit 0: no difference, 1: differences)
  chg-check show            the snapshot of now, printed, nothing saved

What a snapshot holds, read over SSH from edge1, edge2, core1 and core2 (netops, vtysh) and from probe-history:
  - every OSPF adjacency (router, neighbor, state, interface)
  - every BGP session (router, peer, state, prefixes received)
  - every route each router selected (protocol and next hops)
  - whether a router is drained (max-metric router-lsa administrative, bgp graceful-shutdown)
  - each customer's probe loss over the last 60 s (shop, web1, web2)
It never changes anything. Writing such a script is ntest-check-prepost's subject; here it is a tool you use.
"""
import json
import os
import pathlib
import subprocess
import sys
import time

sys.path.insert(0, "/opt/copperleaf/tools")
import probelib  # noqa: E402

ROUTERS = ["edge1", "edge2", "core1", "core2"]
unread = {}   # router: why SSH to it failed (exit code 255); a snapshot without it is not a snapshot of the network


def vtysh(router, cmd):
    r = subprocess.run(["ssh", router, cmd], capture_output=True, text=True, timeout=20, stdin=subprocess.DEVNULL)
    if r.returncode == 255:
        unread.setdefault(router, r.stderr.strip() or "ssh exit code 255")
    return r.stdout


def incomplete():
    """Exit 1 when a router couldn't be read: the snapshot printed and saved above is missing it."""
    if unread:
        for r, why in unread.items():
            print(f"chg-check: couldn't read {r} over SSH: {why}", file=sys.stderr)
        sys.exit(1)


def vjson(router, cmd):
    try:
        return json.loads(vtysh(router, cmd) or "{}")
    except ValueError:
        return {}


def snapshot():
    snap = {"taken": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "ospf": [], "bgp": [], "routes": {},
            "drained": {}, "probes": {}}
    for r in ROUTERS:
        for nbr, entries in sorted(vjson(r, "show ip ospf neighbor json").get("neighbors", {}).items()):
            for e in entries:
                snap["ospf"].append({"router": r, "neighbor": nbr, "state": e.get("nbrState", "").split("/")[0],
                                     "interface": (e.get("ifaceName") or "").split(":")[0]})
        peers = vjson(r, "show bgp summary json").get("ipv4Unicast", {}).get("peers", {})
        for p, d in sorted(peers.items()):
            snap["bgp"].append({"router": r, "peer": p, "description": d.get("desc", ""), "state": d.get("state"),
                                "received": d.get("pfxRcd", 0)})
        routes = {}
        for pfx, alts in sorted(vjson(r, "show ip route json").items()):
            for a in alts:
                if a.get("selected"):
                    hops = sorted(f"{h.get('ip', 'direct')}%{h.get('interfaceName', '')}" for h in a.get("nexthops", [])
                                  if h.get("active"))
                    routes[pfx] = f"{a.get('protocol')} via {', '.join(hops) or 'nothing'}"
        snap["routes"][r] = routes
        run = vtysh(r, "show running-config")
        snap["drained"][r] = [x for x, line in (("ospf max-metric", " max-metric router-lsa administrative"),
                                                ("bgp graceful-shutdown", " bgp graceful-shutdown")) if line in run.splitlines()]
    rs = probelib.rows(since=time.time() - 61)
    for c in ("cust1", "cust2"):
        snap["probes"][c] = {t: probelib.loss(rs, c, t)[2] for t in ("shop", "web1", "web2")}
    return snap


def summary(s):
    lines = [f"Snapshot {s['taken']}"]
    down = [f"{a['router']}→{a['neighbor']} {a['state']}" for a in s["ospf"] if a["state"] != "Full"]
    lines.append(f"- OSPF adjacencies: {len(s['ospf'])}, not Full: {', '.join(down) or 'none'}")
    bad = [f"{b['router']}→{b['peer']} ({b['description']}) {b['state']}" for b in s["bgp"] if b["state"] != "Established"]
    lines.append(f"- BGP sessions: {len(s['bgp'])}, not Established: {', '.join(bad) or 'none'}")
    lines.append("- routes selected: " + ", ".join(f"{r} {len(v)}" for r, v in s["routes"].items()))
    dr = [f"{r} ({', '.join(v)})" for r, v in s["drained"].items() if v]
    lines.append(f"- drained: {', '.join(dr) or 'none'}")
    for c, v in s["probes"].items():
        lines.append(f"- {c} probe loss, last 60 s: shop {v['shop']}%, web1 {v['web1']}%, web2 {v['web2']}%")
    return "\n".join(lines)


def diff(a, b):
    out = []
    key = lambda x: (x["router"], x["neighbor"]) if "neighbor" in x else (x["router"], x["peer"])
    for kind, fields in (("ospf", ("state", "interface")), ("bgp", ("state",))):
        A, B = {key(x): x for x in a[kind]}, {key(x): x for x in b[kind]}
        for k in sorted(set(A) | set(B)):
            if k not in B:
                out.append(f"{kind}: {k[0]} lost {k[1]} (was {A[k]['state']})")
            elif k not in A:
                out.append(f"{kind}: {k[0]} gained {k[1]} ({B[k]['state']})")
            else:
                for f in fields:
                    if A[k][f] != B[k][f]:
                        out.append(f"{kind}: {k[0]}→{k[1]} {f} {A[k][f]} → {B[k][f]}")
    for r in ROUTERS:
        ra, rb = a["routes"].get(r, {}), b["routes"].get(r, {})
        for p in sorted(set(ra) | set(rb)):
            if ra.get(p) != rb.get(p):
                out.append(f"route: {r} {p}: {ra.get(p, 'none')} → {rb.get(p, 'none')}")
        if a["drained"].get(r) != b["drained"].get(r):
            out.append(f"drain: {r} {a['drained'].get(r) or 'not drained'} → {b['drained'].get(r) or 'not drained'}")
    return out


def attach(chg, path, text):
    r = subprocess.run(["chg", "number", chg], capture_output=True, text=True, stdin=subprocess.DEVNULL)
    if r.returncode:
        sys.exit(f"chg-check: chg number {chg} failed, saved {path} only:\n{r.stderr.strip()}")
    n = r.stdout.strip()
    if not n:
        print(f"no change request whose title starts with {chg} in ops/tracker: saved {path} only")
        return
    if subprocess.run(["chg", "attach", n, str(path)], stdin=subprocess.DEVNULL).returncode:
        sys.exit(f"chg-check: attaching {path.name} to #{n} failed (chg attach above)")
    r = subprocess.run(["chg", "comment", n, text], capture_output=True, text=True, stdin=subprocess.DEVNULL)
    if r.returncode:
        sys.exit(f"chg-check: the comment on #{n} failed:\n{r.stderr.strip()}")


if len(sys.argv) < 2 or sys.argv[1] not in ("pre", "post", "diff", "show"):
    sys.exit(__doc__)
act = sys.argv[1]
if act == "show":
    s = snapshot()
    print(summary(s))
    incomplete()
    sys.exit(0)
if len(sys.argv) < 3:
    sys.exit("usage: chg-check pre|post|diff CHG-ID")
chg = sys.argv[2].upper()
d = pathlib.Path(os.path.expanduser("~/changes")) / chg
d.mkdir(parents=True, exist_ok=True)
if act in ("pre", "post"):
    s = snapshot()
    if unread:   # nothing saved or posted: a pre.json or post.json without a router would pass for a real one
        print(summary(s))
        incomplete()
    p = d / f"{act}.json"
    p.write_text(json.dumps(s, indent=1) + "\n")
    print(summary(s))
    print(f"saved {p}")
    text = f"**{act}-check** ({p.name} attached)\n\n" + summary(s)
    if act == "post" and (d / "pre.json").exists():
        ds = diff(json.loads((d / "pre.json").read_text()), s)
        print("\nCompared with the pre-check:" + ("\n  " + "\n  ".join(ds) if ds else " no difference"))
        text += "\n\n**Compared with the pre-check:**" + ("\n" + "\n".join(f"- {x}" for x in ds) if ds else " no difference")
    attach(chg, p, text)
    sys.exit(0)
try:
    ds = diff(json.loads((d / "pre.json").read_text()), json.loads((d / "post.json").read_text()))
except FileNotFoundError as e:
    sys.exit(f"no {e.filename}: run chg-check pre and post first")
print("\n".join(ds) if ds else "no difference between the pre-check and the post-check")
sys.exit(1 if ds else 0)
EOF_COPPERLEAF
chmod 755 /opt/copperleaf/tools/chg-check
mkdir -p /opt/copperleaf/tools
cat > /opt/copperleaf/tools/chg-watch <<'EOF_COPPERLEAF'
#!/opt/pyite/venv/bin/python3
"""chg-watch: the change window's rollback trigger, watched (ctl, lab module ops-change).

  chg-watch [--loss PCT] [--for SECONDS] [--once]

Every 5 seconds: for each customer (cust1 behind isp1, cust2 behind isp2), the loss of the probe "shop" (web1 or
web2 answered) over the last SECONDS (default 30), from probe-history's record. When either customer's loss is over
PCT (default 1) it prints TRIGGER with the value and the time: the measured condition a change request names as its
rollback trigger. --once prints one line and exits (0: under the trigger, 3: over it, 4: a customer has no probe
results in the window, so nothing was measured). Ctrl-C ends it.
"""
import argparse
import sys
import time

sys.path.insert(0, "/opt/copperleaf/tools")
import probelib  # noqa: E402

ap = argparse.ArgumentParser(prog="chg-watch")
ap.add_argument("--loss", type=float, default=1.0, help="loss in percent that fires the trigger (default 1)")
ap.add_argument("--for", dest="secs", type=int, default=30, help="the window, in seconds (default 30)")
ap.add_argument("--once", action="store_true")
a = ap.parse_args()
try:
    while True:
        now = time.time()
        rs = probelib.rows(since=now - a.secs - 1)
        parts, fired, blind = [], [], []
        for c in ("cust1", "cust2"):
            f, p, pct = probelib.loss(rs, c)
            parts.append(f"{c} {pct:5.1f}% ({f}/{p})")
            if pct > a.loss:
                fired.append(f"{c} {pct}%")
            if p == 0:
                blind.append(c)
        stamp = time.strftime("%H:%M:%SZ", time.gmtime(now))
        line = f"{stamp}  shop loss over the last {a.secs}s: " + "   ".join(parts)
        if fired:
            line += f"   TRIGGER: over {a.loss}% ({', '.join(fired)})"
        print(line, flush=True)
        if a.once:
            if blind and not fired:
                print(f"chg-watch: no probe results from {', '.join(blind)} in the last {a.secs}s "
                      "(is probe-history running? systemctl status probe-history)", file=sys.stderr)
                sys.exit(4)
            sys.exit(3 if fired else 0)
        time.sleep(5)
except KeyboardInterrupt:
    pass
EOF_COPPERLEAF
chmod 755 /opt/copperleaf/tools/chg-watch
mkdir -p /opt/copperleaf/tools
cat > /opt/copperleaf/tools/pr <<'EOF_COPPERLEAF'
#!/bin/bash
# pr: pull requests and pipeline runs of netops/network, through Gitea's API (lab module ops-change)
#   pr open [TITLE] [CHG#]  push the current branch and open a pull request into main; CHG# (the change
#                         request's issue number in ops/tracker) goes in its description as Change: ops/tracker#N
#   pr list               the open pull requests
#   pr checks N           the checks (commit statuses) and reviews on pull request N
#   pr merge N [STYLE]    merge N, waiting up to 4 minutes for its approval and checks. STYLE: merge (a merge
#                         commit, the default), squash, or fast-forward-only (the branch simply moves forward)
#   pr runs [COUNT]       the last pipeline runs, each with its jobs and their state
#   pr log JOB            the log of one job (its number from pr runs)
REPO=netops/network
API=http://git:3000/api/v1/repos/$REPO
T=$(cat ~/.config/gitea/token)
set -o pipefail   # `api ... | jq` fails when api does
# api METHOD PATH [CURL-ARGS]: Gitea's reply on stdout. When Gitea refuses the call (HTTP 400 or more) or doesn't
# answer, the reply goes to stderr instead, with the HTTP code, and api returns 1.
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$API$p" "$@") && [ "$c" -lt 400 ]; then
    cat "$f"; rm -f "$f"; return 0
  fi
  echo "pr: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
show() { jq -r '"#\(.number) \(.title) (\(.head.label) -> \(.base.ref)) \(.html_url // "")"'; }
case $1 in
  open)
    b=$(git rev-parse --abbrev-ref HEAD)
    git push -q -u origin "$b" || exit 1
    title=${2:-$(git log -1 --format=%s)}
    body=""; [ -n "$3" ] && body="Change: ops/tracker#$3"
    api POST /pulls -d "$(jq -n --arg t "$title" --arg h "$b" --arg d "$body" '{title: $t, head: $h, base: "main", body: $d}')" | show ;;
  list)
    api GET "/pulls?state=open" | jq -r '.[] | "#\(.number) \(.user.login): \(.title) (\(.head.label) -> \(.base.ref))"' ;;
  checks)
    sha=$(api GET "/pulls/$2" | jq -r .head.sha) || exit 1
    echo "pull request #$2, head ${sha:0:10}:"
    api GET "/commits/$sha/statuses?limit=50" | jq -r 'sort_by(-.id) | unique_by(.context) | .[] | "  check  \(.context): \(.status) (\(.description))"' || exit 1
    api GET "/pulls/$2/reviews" | jq -r '.[] | "  review \(.user.login): \(.state) on \(.commit_id[0:10])"' ;;
  merge)
    style=${3:-merge}
    [ -n "$2" ] || { echo "pr merge: which pull request? pr list shows the open ones"; exit 1; }
    for i in $(seq 48); do
      # Gitea answers 405 until approval and checks allow the merge: read its code here, don't stop on it
      out=$(curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" -H "Content-Type: application/json" -X POST \
              "$API/pulls/$2/merge" -d "{\"Do\": \"$style\"}" -w '\n%{http_code}')
      code=$(tail -n1 <<<"$out")
      case $code in
        200) echo "merged #$2 ($style)"; exit 0 ;;
        401|403|404|422)   # a refusal that waiting does not change
           echo "pr: POST /pulls/$2/merge: Gitea answered HTTP $code:" >&2; head -n -1 <<<"$out" >&2; exit 1 ;;
        *) msg=$(head -n -1 <<<"$out" | jq -r '.message // empty' 2>/dev/null)
           [ "$msg" != "$last" ] && echo "not yet: ${msg:-HTTP $code}" && last=$msg ;;
      esac
      sleep 5
    done
    echo "gave up after 4 minutes: pr checks $2 shows what is missing"; exit 1 ;;
  runs)
    api GET "/actions/runs?limit=${2:-5}" | jq -r '.workflow_runs[] | "\(.id)\t\(.status) \(.conclusion // "")\t\(.event) \(.head_branch // "")\t\(.head_sha[0:10]) \(.display_title)"' |
    while IFS=$'\t' read -r id state where what; do
      echo "run $id: $where, $what: $state"
      api GET "/actions/runs/$id/jobs" | jq -r '.jobs[] | "    job \(.id) \(.name): \(.status) \(.conclusion // "")"' || exit 1
    done ;;
  log)
    api GET "/actions/jobs/$2/logs" | sed -E 's/^[0-9T:.-]+Z //' ;;
  *)
    sed -n '3,12p' "$0"; exit 1 ;;
esac
EOF_COPPERLEAF
chmod 755 /opt/copperleaf/tools/pr
mkdir -p /opt/copperleaf/tools
cat > /opt/copperleaf/tools/probe-history <<'EOF_COPPERLEAF'
#!/opt/pyite/venv/bin/python3
"""probe-history: the team's small record of what the customers saw (ctl, lab module ops-change).

Every second it reads the two customers' ops-probe metrics (cust1 and cust2, port 9115 on the ops LAN) and appends
one JSON line per customer and target to /var/log/probe-history.jsonl:

  {"ts": "2026-12-24T18:02:03Z", "t": 1798135323.0, "customer": "cust2", "target": "shop",
   "ok": 1, "probes": 412, "failures": 3}

ok is the last probe's result (ops_probe_success), probes and failures are ops-probe's counters
(ops_probe_probes_total, ops_probe_failures_total). Loss over a window is the growth of failures divided by the
growth of probes between two lines of the same customer and target: chg-watch and chg-check read it that way.
A customer whose metrics don't answer gets a line with "ok": null (the probe itself, not the shop, is unreachable).
It stands in for the Prometheus server a bigger team would run; it keeps the last 6 hours.
"""
import json
import re
import time
import urllib.request

CUSTOMERS = {"cust1": "http://192.168.0.41:9115/metrics", "cust2": "http://192.168.0.42:9115/metrics"}
LOG = "/var/log/probe-history.jsonl"
KEEP = 6 * 3600
LINE = re.compile(r'^(ops_probe_success|ops_probe_probes_total|ops_probe_failures_total)\{([^}]*)\} ([0-9.eE+-]+)$')


def read(url):
    out = {}
    with urllib.request.urlopen(url, timeout=0.8) as r:
        for line in r.read().decode().splitlines():
            m = LINE.match(line)
            if m:
                tgt = re.search(r'target="([^"]+)"', m.group(2)).group(1)
                out.setdefault(tgt, {})[m.group(1)] = float(m.group(3))
    return out


def trim():
    try:
        lines = open(LOG).readlines()
    except FileNotFoundError:
        return
    cut = time.time() - KEEP
    keep = [l for l in lines if json.loads(l).get("t", 0) >= cut]
    if len(keep) < len(lines):
        open(LOG, "w").writelines(keep)


n = 0
while True:
    t0 = time.time()
    rows = []
    for cust, url in CUSTOMERS.items():
        ts = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(t0))
        try:
            for tgt, m in sorted(read(url).items()):
                rows.append({"ts": ts, "t": round(t0, 1), "customer": cust, "target": tgt,
                             "ok": int(m.get("ops_probe_success", 0)), "probes": int(m.get("ops_probe_probes_total", 0)),
                             "failures": int(m.get("ops_probe_failures_total", 0))})
        except (OSError, ValueError, AttributeError):
            rows.append({"ts": ts, "t": round(t0, 1), "customer": cust, "target": None, "ok": None})
    with open(LOG, "a") as f:
        for r in rows:
            f.write(json.dumps(r) + "\n")
    n += 1
    if n % 600 == 0:
        trim()
    time.sleep(max(0.1, 1 - (time.time() - t0)))
EOF_COPPERLEAF
chmod 755 /opt/copperleaf/tools/probe-history
mkdir -p /opt/copperleaf/tools
cat > /opt/copperleaf/tools/probelib.py <<'EOF_COPPERLEAF'
"""Loss from probe-history's record (/var/log/probe-history.jsonl): shared by chg-watch and chg-check."""
import json

LOG = "/var/log/probe-history.jsonl"


def rows(since=0.0, until=None):
    out = []
    try:
        with open(LOG) as f:
            for line in f:
                r = json.loads(line)
                if r.get("target") and r["t"] >= since and (until is None or r["t"] <= until):
                    out.append(r)
    except FileNotFoundError:
        pass
    return out


def loss(rs, customer, target="shop"):
    """(failed probes, probes, loss in %) between the first and the last line of one customer and target."""
    mine = [r for r in rs if r["customer"] == customer and r["target"] == target]
    if len(mine) < 2:
        return 0, 0, 0.0
    probes = mine[-1]["probes"] - mine[0]["probes"]
    failed = mine[-1]["failures"] - mine[0]["failures"]
    if probes <= 0:          # ops-probe restarted: its counters began again
        return 0, 0, 0.0
    return failed, probes, round(100.0 * failed / probes, 1)


def worst_window(rs, customer, target="shop", seconds=30):
    """The highest loss over any window of `seconds` in rs, and when that window ended."""
    mine = [r for r in rs if r["customer"] == customer and r["target"] == target]
    best, at, j = 0.0, None, 0
    for i, r in enumerate(mine):
        while mine[j]["t"] < r["t"] - seconds:
            j += 1
        p = r["probes"] - mine[j]["probes"]
        if p >= seconds * 0.8:
            pct = 100.0 * (r["failures"] - mine[j]["failures"]) / p
            if pct > best:
                best, at = pct, r["ts"]
    return round(best, 1), at
EOF_COPPERLEAF
chmod 644 /opt/copperleaf/tools/probelib.py
mkdir -p /opt/copperleaf/tools
cat > /opt/copperleaf/tools/nb-seed <<'EOF_COPPERLEAF'
#!/opt/pyite/venv/bin/python3
"""nb-seed: load Copperleaf's fixture (copperleaf-netbox.yml) into NetBox, from scratch.

    nb-seed [FIXTURE]          default /opt/copperleaf/copperleaf-netbox.yml; NETBOX_URL and NETBOX_TOKEN from the env

Safe to run again: it first deletes every object of the kinds it loads (this NetBox holds only Copperleaf), then
creates them all, so a re-run resets NetBox to the fixture. Every write carries a change-log message
("nb-seed: ..."), so NetBox's change log shows where the data came from. When done it writes /run/pyite-nb-seeded
(the seconds it took), which the labs' checks wait for.
"""
import sys
import time

sys.path.insert(0, "/opt/copperleaf/tools")
import docslib  # noqa: E402

MSG = "nb-seed: Copperleaf fixture"
start = time.time()
path = sys.argv[1] if len(sys.argv) > 1 else docslib.FIXTURE
nb = docslib.connect()
docslib.wait_for_netbox(nb)
data = docslib.from_fixture(path)["raw"]


def wipe(endpoint, **flt):
    objs = list(endpoint.filter(**flt)) if flt else list(endpoint.all())
    if objs:
        endpoint.delete(objs)


def bulk(endpoint, items):
    """Create a list of objects in one request; every item gets the change-log message."""
    if not items:
        return []
    for it in items:
        it["changelog_message"] = MSG
    out = endpoint.create(items)
    return out if isinstance(out, list) else [out]


# ---- reset: the newest kinds first, so nothing is still in use when it goes
for ep in (nb.extras.journal_entries, nb.tenancy.contact_assignments, nb.ipam.services, nb.dcim.cables):
    wipe(ep)
for d in nb.dcim.devices.all():                     # the primary address first, or the address can't go
    if d.primary_ip4:
        d.update({"primary_ip4": None})
for ep in (nb.ipam.ip_addresses, nb.dcim.devices, nb.ipam.prefixes, nb.tenancy.contacts, nb.tenancy.contact_roles,
           nb.dcim.platforms, nb.dcim.device_types, nb.dcim.device_roles, nb.dcim.manufacturers, nb.dcim.sites):
    wipe(ep)
wipe(nb.extras.custom_fields, name="depends_on")

# ---- the catalogue
site = {s.name: s.id for s in bulk(nb.dcim.sites, [dict(s) for s in data["sites"]])}
mfr = {m.name: m.id for m in bulk(nb.dcim.manufacturers, [dict(m) for m in data["manufacturers"]])}
dtype = {t.model: t.id for t in bulk(nb.dcim.device_types, [
    {"model": t["model"], "slug": t["slug"], "manufacturer": mfr[t["manufacturer"]]} for t in data["device_types"]])}
role = {r.name: r.id for r in bulk(nb.dcim.device_roles, [dict(r) for r in data["device_roles"]])}
plat = {p.name: p.id for p in bulk(nb.dcim.platforms, [
    {"name": p["name"], "slug": p["slug"], "manufacturer": mfr[p["manufacturer"]]} for p in data["platforms"]])}
crole = {r.name: r.id for r in bulk(nb.tenancy.contact_roles, [dict(r) for r in data["contact_roles"]])}
contact = {c.name: c.id for c in bulk(nb.tenancy.contacts, [dict(c) for c in data["contacts"]])}
nb.extras.custom_fields.create({
    "name": "depends_on", "label": "Depends on", "type": "multiobject", "related_object_type": "dcim.device",
    "object_types": ["ipam.service"], "required": False,
    "description": "the devices this service's traffic needs: if one fails, the service may fail"})

# ---- devices, interfaces, addresses
dev = {d.name: d.id for d in bulk(nb.dcim.devices, [
    {"name": d["name"], "site": site[d["site"]], "role": role[d["role"]], "device_type": dtype[d["device_type"]],
     "platform": plat.get(d.get("platform")), "status": d.get("status", "active"),
     "description": d.get("description", "")} for d in data["devices"]])}
ifs = []
for d in data["devices"]:
    for i in d.get("interfaces", []):
        ifs.append({"device": dev[d["name"]], "name": i["name"], "type": i.get("type", "1000base-t"),
                    "description": i.get("description", "") or "", "mgmt_only": bool(i.get("mgmt_only", False)),
                    "enabled": i.get("enabled", True)})
iface = {}
for i in bulk(nb.dcim.interfaces, ifs):
    iface[(i.device.name, i.name)] = i.id
ips = []
for d in data["devices"]:
    for i in d.get("interfaces", []):
        for a in i.get("addresses", []):
            ips.append({"address": a, "status": "active", "assigned_object_type": "dcim.interface",
                        "assigned_object_id": iface[(d["name"], i["name"])]})
ipid = {(i.assigned_object.device.name, i.address): i.id for i in bulk(nb.ipam.ip_addresses, ips)}
for d in data["devices"]:
    if d.get("primary_ip4"):
        nb.dcim.devices.get(dev[d["name"]]).update(
            {"primary_ip4": ipid[(d["name"], d["primary_ip4"])], "changelog_message": MSG})

# ---- cables, prefixes
bulk(nb.dcim.cables, [
    {"a_terminations": [{"object_type": "dcim.interface", "object_id": iface[tuple(c["a"])]}],
     "b_terminations": [{"object_type": "dcim.interface", "object_id": iface[tuple(c["b"])]}],
     "status": c.get("status", "connected"), "label": c.get("label", ""), "type": "cat6"} for c in data["cables"]])
bulk(nb.ipam.prefixes, [dict(p) for p in data["prefixes"]])

# ---- services (on a device: parent_object_* since NetBox 4.3), their dependencies and contacts
svcs = bulk(nb.ipam.services, [
    {"parent_object_type": "dcim.device", "parent_object_id": dev[s["device"]], "name": s["name"],
     "protocol": s.get("protocol", "tcp"), "ports": s["ports"], "description": s.get("description", ""),
     "custom_fields": {"depends_on": [dev[x] for x in s.get("depends_on", [])]}} for s in data["services"]])
assign = []
for s, obj in zip(data["services"], svcs):
    for c, r in s.get("contacts", []):
        assign.append({"object_type": "ipam.service", "object_id": obj.id, "contact": contact[c], "role": crole[r],
                       "priority": "primary"})
for d in data["devices"]:
    for c, r in d.get("contacts", []):
        assign.append({"object_type": "dcim.device", "object_id": dev[d["name"]], "contact": contact[c],
                       "role": crole[r], "priority": "primary"})
bulk(nb.tenancy.contact_assignments, assign)
bulk(nb.extras.journal_entries, [
    {"assigned_object_type": "dcim.device", "assigned_object_id": dev[j["device"]], "kind": j.get("kind", "info"),
     "comments": j["comments"]} for j in data.get("journal", [])])

took = time.time() - start
with open("/run/pyite-nb-seeded", "w") as f:
    f.write(f"{took:.1f}\n")
print(f"nb-seed: {len(dev)} devices, {len(iface)} interfaces, {len(data['cables'])} cables, {len(ips)} addresses, "
      f"{len(data['prefixes'])} prefixes, {len(svcs)} services, {len(contact)} contacts in {took:.1f} s")
EOF_COPPERLEAF
chmod 755 /opt/copperleaf/tools/nb-seed
mkdir -p /opt/copperleaf/tools
cat > /opt/copperleaf/tools/docslib.py <<'EOF_COPPERLEAF'
"""docslib: Copperleaf's network as one plain data model, read from NetBox or from the fixture file.

nb-seed, docs-reconcile and docs-generate all use it, so they agree on what "the documented network" is:

    model = docslib.from_netbox(url, token)          # what NetBox holds now
    model = docslib.from_fixture("copperleaf-netbox.yml")   # the same shape, straight from the file

The model is a dict:
    devices:  {name: {site, role, device_type, platform, status, description, primary_ip4,
                      interfaces: {name: {type, description, mgmt_only, enabled, addresses: [cidr]}},
                      contacts: [[contact, role]]}}
    cables:   [{a: [device, interface], b: [device, interface], status, label}]
    prefixes: [{prefix, status, description}]
    services: [{name, device, protocol, ports, description, depends_on: [device], contacts: [[contact, role]]}]
    contacts: {name: {title, email, phone}}
    journal:  [{device, kind, comments}]
"""
import os
import time

import yaml

FIXTURE = os.environ.get("COPPERLEAF_FIXTURE", "/opt/copperleaf/copperleaf-netbox.yml")


def from_fixture(path=FIXTURE):
    with open(path) as f:
        data = yaml.safe_load(f)
    devices = {}
    for d in data["devices"]:
        ifaces = {}
        for i in d.get("interfaces", []):
            ifaces[i["name"]] = {"type": i.get("type", "1000base-t"), "description": i.get("description", "") or "",
                                 "mgmt_only": bool(i.get("mgmt_only", False)), "enabled": i.get("enabled", True),
                                 "addresses": list(i.get("addresses", []))}
        devices[d["name"]] = {"site": d["site"], "role": d["role"], "device_type": d["device_type"],
                              "platform": d.get("platform"), "status": d.get("status", "active"),
                              "description": d.get("description", ""), "primary_ip4": d.get("primary_ip4"),
                              "interfaces": ifaces, "contacts": [list(c) for c in d.get("contacts", [])]}
    cables = [{"a": list(c["a"]), "b": list(c["b"]), "status": c.get("status", "connected"),
               "label": c.get("label", "")} for c in data.get("cables", [])]
    services = [{"name": s["name"], "device": s["device"], "protocol": s.get("protocol", "tcp"),
                 "ports": list(s.get("ports", [])), "description": s.get("description", ""),
                 "depends_on": sorted(s.get("depends_on", [])), "contacts": [list(c) for c in s.get("contacts", [])]}
                for s in data.get("services", [])]
    return {"source": f"fixture {os.path.basename(path)}", "raw": data, "devices": devices, "cables": cables,
            "prefixes": [dict(p) for p in data.get("prefixes", [])], "services": services,
            "contacts": {c["name"]: {k: c.get(k, "") for k in ("title", "email", "phone")}
                         for c in data.get("contacts", [])},
            "journal": [dict(j) for j in data.get("journal", [])]}


def connect(url=None, token=None):
    """A pynetbox API object for NetBox (NETBOX_URL and NETBOX_TOKEN from the environment by default)."""
    import pynetbox
    return pynetbox.api(url or os.environ["NETBOX_URL"], token=token or os.environ["NETBOX_TOKEN"])


def wait_for_netbox(nb, seconds=300):
    """Wait until NetBox's API answers (it is up about 15 s after the lab starts)."""
    deadline = time.time() + seconds
    while True:
        try:
            return nb.status()
        except Exception:
            if time.time() > deadline:
                raise
            time.sleep(2)


def _val(x):
    """A choice field's value (status, type, kind) whatever shape pynetbox gives it."""
    if x is None:
        return None
    return getattr(x, "value", x)


def _ends(terminations):
    out = []
    for t in terminations or []:
        obj = t.object if hasattr(t, "object") else t["object"]
        dev = obj.device.name if hasattr(obj, "device") else obj["device"]["name"]
        name = obj.name if hasattr(obj, "name") else obj["name"]
        out.append([dev, name])
    return out


def from_netbox(nb=None):
    nb = nb or connect()
    devices = {}
    for d in nb.dcim.devices.all():
        devices[d.name] = {"site": d.site.name, "role": d.role.name, "device_type": d.device_type.model,
                           "platform": d.platform.name if d.platform else None, "status": _val(d.status),
                           "description": d.description or "",
                           "primary_ip4": d.primary_ip4.address if d.primary_ip4 else None,
                           "interfaces": {}, "contacts": [], "id": d.id}
    by_id = {v["id"]: k for k, v in devices.items()}
    for i in nb.dcim.interfaces.all():
        devices[i.device.name]["interfaces"][i.name] = {
            "type": _val(i.type), "description": i.description or "", "mgmt_only": bool(i.mgmt_only),
            "enabled": bool(i.enabled), "addresses": [], "id": i.id}
    for ip in nb.ipam.ip_addresses.all():
        o = ip.assigned_object
        if o is not None and getattr(ip, "assigned_object_type", "") == "dcim.interface":
            devices[o.device.name]["interfaces"][o.name]["addresses"].append(ip.address)
    for dev in devices.values():
        for i in dev["interfaces"].values():
            i["addresses"].sort()
    cables = []
    for c in nb.dcim.cables.all():
        a, b = _ends(c.a_terminations), _ends(c.b_terminations)
        if len(a) == 1 and len(b) == 1:
            cables.append({"a": a[0], "b": b[0], "status": _val(c.status), "label": c.label or "", "id": c.id})
    contacts = {c.name: {"title": c.title or "", "email": c.email or "", "phone": c.phone or "", "id": c.id}
                for c in nb.tenancy.contacts.all()}
    services, svc_by_id = [], {}
    for s in nb.ipam.services.all():
        dev = getattr(s, "device", None)
        if dev is not None:
            dname = dev.name
        else:   # NetBox 4.3 and later: a service belongs to a parent object
            dname = by_id.get(s.parent_object_id) if getattr(s, "parent_object_type", "") == "dcim.device" else None
        deps = (s.custom_fields or {}).get("depends_on") or []
        svc = {"name": s.name, "device": dname, "protocol": _val(s.protocol), "ports": list(s.ports),
               "description": s.description or "",
               "depends_on": sorted(x["name"] if isinstance(x, dict) else getattr(x, "name", str(x)) for x in deps),
               "contacts": [], "id": s.id}
        services.append(svc)
        svc_by_id[s.id] = svc
    for a in nb.tenancy.contact_assignments.all():
        pair = [a.contact.name, a.role.name if a.role else ""]
        if a.object_type == "dcim.device" and a.object_id in by_id:
            devices[by_id[a.object_id]]["contacts"].append(pair)
        elif a.object_type == "ipam.service" and a.object_id in svc_by_id:
            svc_by_id[a.object_id]["contacts"].append(pair)
    journal = []
    for j in nb.extras.journal_entries.all():
        if j.assigned_object_type == "dcim.device" and j.assigned_object_id in by_id:
            journal.append({"device": by_id[j.assigned_object_id], "kind": _val(j.kind), "comments": j.comments})
    prefixes = [{"prefix": p.prefix, "status": _val(p.status), "description": p.description or ""}
                for p in nb.ipam.prefixes.all()]
    services.sort(key=lambda s: (s["name"], s["device"] or ""))
    return {"source": f"NetBox {nb.base_url.rsplit('/api', 1)[0]}", "devices": devices, "cables": cables,
            "prefixes": prefixes, "services": services, "contacts": contacts, "journal": journal}


def load(source):
    """source: 'netbox' (NETBOX_URL/NETBOX_TOKEN) or a path to the fixture file."""
    return from_netbox() if source == "netbox" else from_fixture(source)


def link_key(a, b):
    """One key per link whichever end is written first: ((device, interface), (device, interface)), sorted."""
    return tuple(sorted([tuple(a), tuple(b)]))
EOF_COPPERLEAF
chmod 644 /opt/copperleaf/tools/docslib.py
mkdir -p /opt/copperleaf/keys
cat > /opt/copperleaf/keys/you <<'EOF_COPPERLEAF'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACCqOOZ/DowlSxxlx77NdSEoZl9Sm5tIXm5HgA5mnb09GgAAAKD4cgl4+HIJ
eAAAAAtzc2gtZWQyNTUxOQAAACCqOOZ/DowlSxxlx77NdSEoZl9Sm5tIXm5HgA5mnb09Gg
AAAEBdNpn1p1MQmDkOm7VdLS9I2uP3FFW7PksrXduiOTqx8ao45n8OjCVLHGXHvs11IShm
X1Kbm0hebkeADmadvT0aAAAAFnlvdUBjdGwgKGxhYiB0ZXN0IGtleSkBAgMEBQYH
-----END OPENSSH PRIVATE KEY-----
EOF_COPPERLEAF
chmod 600 /opt/copperleaf/keys/you
mkdir -p /opt/copperleaf/keys
cat > /opt/copperleaf/keys/you.pub <<'EOF_COPPERLEAF'
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKo45n8OjCVLHGXHvs11IShmX1Kbm0hebkeADmadvT0a you@ctl (lab test key)
EOF_COPPERLEAF
chmod 644 /opt/copperleaf/keys/you.pub
mkdir -p /opt/copperleaf
cat > /opt/copperleaf/copperleaf-netbox.yml <<'EOF_COPPERLEAF'
# Copperleaf Outfitters in NetBox: the one source of the IT operations area's documentation.
#
# nb-seed loads this file into NetBox (ops-docs and ops-change, where NetBox runs live); docs-generate reads it
# straight from the file (--fixture) for the modules without NetBox (ops-runbooks, ops-oncall, ops-incident,
# ops-postmortem), so every module's published docs come from the same data. Invented data, written for PYITE.
#
# Format (PYITE's own, kept close to NetBox's objects and field names):
#   sites, manufacturers, device_types, device_roles, platforms, contact_roles, contacts: NetBox's objects as they are
#   devices[].interfaces[]: name, type, description, mgmt_only, enabled (default true), addresses (CIDR list)
#   devices[].contacts / services[].contacts: [contact, role] pairs (NetBox contact assignments)
#   cables[]: a and b are [device, interface]; status connected (default) or planned
#   services[]: on one device; depends_on is the custom field of that name (devices the service's traffic needs)
#   journal[]: journal entries on a device: kind (info, success, warning, danger) and comments
#
# This copy (ops-change, configs/copperleaf-netbox.yml) is the fixture as docs-asbuilt left it: the three
# differences that module seeds are fixed (core1-core2 on eth3, edge2 eth4's description, the shop services'
# dependencies and owner), and the spare edge2 eth5 - core2 eth5 patch for CHG-1001 is recorded.

sites:
  - {name: Harbor Street, slug: harbor-street, status: active, description: "head office and the first server room: edge1, core1, web1, ctl, git, NetBox"}
  - {name: Millbrook, slug: millbrook, status: active, description: "the second server room, 12 km away: edge2, core2, web2"}
  - {name: isp1 (provider), slug: isp1, status: active, description: "isp1's network, AS 64511: not Copperleaf's, recorded for the circuit"}
  - {name: isp2 (provider), slug: isp2, status: active, description: "isp2's network, AS 64512: not Copperleaf's, recorded for the circuit"}

manufacturers:
  - {name: FRRouting, slug: frrouting}
  - {name: Generic, slug: generic}

device_types:
  - {model: FRR router, slug: frr-router, manufacturer: FRRouting}
  - {model: Linux server, slug: linux-server, manufacturer: Generic}
  - {model: Linux bridge, slug: linux-bridge, manufacturer: Generic}

device_roles:
  - {name: Edge router, slug: edge-router, color: ff9800}
  - {name: Core router, slug: core-router, color: 3f51b5}
  - {name: Provider router, slug: provider-router, color: 9e9e9e}
  - {name: Access switch, slug: access-switch, color: 607d8b}
  - {name: Server, slug: server, color: 4caf50}

platforms:
  - {name: FRR 10.4, slug: frr, manufacturer: FRRouting}
  - {name: Debian 13, slug: debian, manufacturer: Generic}
  - {name: Alpine Linux, slug: alpine, manufacturer: Generic}

contact_roles:
  - {name: Owner, slug: owner, description: "decides what the service or device is for, and approves changes to it"}
  - {name: Operator, slug: operator, description: "runs it day to day: the first person to ask"}
  - {name: Provider NOC, slug: provider-noc, description: "the provider's network operations center, for circuit faults"}

contacts:
  - {name: sam, title: Network engineer, email: sam@copperleaf.test, phone: "+1 555 0101"}
  - {name: priya, title: Shop service owner, email: priya@copperleaf.test, phone: "+1 555 0102"}
  - {name: jo, title: Network engineer (on-call partner), email: jo@copperleaf.test, phone: "+1 555 0103"}
  - {name: lee, title: IT operations manager, email: lee@copperleaf.test, phone: "+1 555 0104"}
  - {name: isp1 NOC, title: isp1 network operations, email: noc@isp1.example, phone: "+1 555 0191"}
  - {name: isp2 NOC, title: isp2 network operations, email: noc@isp2.example, phone: "+1 555 0192"}

devices:
  - name: edge1
    site: Harbor Street
    role: Edge router
    device_type: FRR router
    platform: FRR 10.4
    description: "Internet edge 1: eBGP to isp1, iBGP to edge2, OSPF area 0"
    primary_ip4: 192.168.0.1/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: lo, type: virtual, addresses: [10.255.0.1/32], description: ""}
      - {name: eth1, type: 1000base-t, mgmt_only: true, addresses: [192.168.0.1/24], description: ops LAN (sw1)}
      - {name: eth2, type: 1000base-t, addresses: [100.64.1.1/31], description: isp1 (AS64511)}
      - {name: eth3, type: 1000base-t, addresses: [10.0.0.0/31], description: core1}
      - {name: eth4, type: 1000base-t, addresses: [10.0.0.6/31], description: edge2}
  - name: edge2
    site: Millbrook
    role: Edge router
    device_type: FRR router
    platform: FRR 10.4
    description: "Internet edge 2: eBGP to isp2, iBGP to edge1, OSPF area 0"
    primary_ip4: 192.168.0.2/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: lo, type: virtual, addresses: [10.255.0.2/32], description: ""}
      - {name: eth1, type: 1000base-t, mgmt_only: true, addresses: [192.168.0.2/24], description: ops LAN (sw1)}
      - {name: eth2, type: 1000base-t, addresses: [100.64.2.1/31], description: isp2 (AS64512)}
      - {name: eth3, type: 1000base-t, addresses: [10.0.0.2/31], description: core2}
      - {name: eth4, type: 1000base-t, addresses: [10.0.0.7/31], description: edge1}
      - {name: eth5, type: 1000base-t, description: "spare: second port to core2 (patched for CHG-1001)"}
  - name: core1
    site: Harbor Street
    role: Core router
    device_type: FRR router
    platform: FRR 10.4
    description: "Harbor Street core: OSPF area 0, the gateway of web1's shop LAN"
    primary_ip4: 192.168.0.3/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: lo, type: virtual, addresses: [10.255.0.3/32], description: ""}
      - {name: eth1, type: 1000base-t, mgmt_only: true, addresses: [192.168.0.3/24], description: ops LAN (sw1)}
      - {name: eth2, type: 1000base-t, addresses: [10.0.0.1/31], description: edge1}
      - {name: eth3, type: 1000base-t, addresses: [10.0.0.4/31], description: core2}
      - {name: eth4, type: 1000base-t, addresses: [198.51.100.1/26], description: shop LAN (web1)}
  - name: core2
    site: Millbrook
    role: Core router
    device_type: FRR router
    platform: FRR 10.4
    description: "Millbrook core: OSPF area 0, the gateway of web2's shop LAN"
    primary_ip4: 192.168.0.4/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: lo, type: virtual, addresses: [10.255.0.4/32], description: ""}
      - {name: eth1, type: 1000base-t, mgmt_only: true, addresses: [192.168.0.4/24], description: ops LAN (sw1)}
      - {name: eth2, type: 1000base-t, addresses: [10.0.0.3/31], description: edge2}
      - {name: eth3, type: 1000base-t, addresses: [10.0.0.5/31], description: core1}
      - {name: eth4, type: 1000base-t, addresses: [198.51.100.65/26], description: shop LAN (web2)}
      - {name: eth5, type: 1000base-t, description: "spare: second port to edge2 (patched for CHG-1001)"}
  - name: isp1
    site: isp1 (provider)
    role: Provider router
    device_type: FRR router
    description: "isp1's router on the edge1 circuit (AS 64511); not managed by Copperleaf"
    contacts: [[isp1 NOC, Provider NOC]]
    interfaces:
      - {name: eth1, type: 1000base-t, addresses: [100.64.1.0/31], description: Copperleaf edge1 (AS64500)}
  - name: isp2
    site: isp2 (provider)
    role: Provider router
    device_type: FRR router
    description: "isp2's router on the edge2 circuit (AS 64512); not managed by Copperleaf"
    contacts: [[isp2 NOC, Provider NOC]]
    interfaces:
      - {name: eth1, type: 1000base-t, addresses: [100.64.2.0/31], description: Copperleaf edge2 (AS64500)}
  - name: sw1
    site: Harbor Street
    role: Access switch
    device_type: Linux bridge
    platform: Alpine Linux
    description: "the ops LAN switch (192.168.0.0/24): management only, not routed"
    contacts: [[sam, Operator]]
    interfaces:
      - {name: eth1, type: 1000base-t, description: ctl}
      - {name: eth2, type: 1000base-t, description: git}
      - {name: eth3, type: 1000base-t, description: edge1}
      - {name: eth4, type: 1000base-t, description: edge2}
      - {name: eth5, type: 1000base-t, description: core1}
      - {name: eth6, type: 1000base-t, description: core2}
      - {name: eth7, type: 1000base-t, description: web1}
      - {name: eth8, type: 1000base-t, description: web2}
      - {name: eth9, type: 1000base-t, description: netbox}
      - {name: eth10, type: 1000base-t, description: pg}
      - {name: eth11, type: 1000base-t, description: valkey}
  - name: web1
    site: Harbor Street
    role: Server
    device_type: Linux server
    platform: Debian 13
    description: "the shop, Harbor Street: nginx on 198.51.100.10"
    primary_ip4: 192.168.0.31/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: eth1, type: 1000base-t, mgmt_only: true, addresses: [192.168.0.31/24], description: ops LAN (sw1)}
      - {name: eth2, type: 1000base-t, addresses: [198.51.100.10/26], description: shop LAN (core1)}
  - name: web2
    site: Millbrook
    role: Server
    device_type: Linux server
    platform: Debian 13
    description: "the shop, Millbrook: nginx on 198.51.100.74"
    primary_ip4: 192.168.0.32/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: eth1, type: 1000base-t, mgmt_only: true, addresses: [192.168.0.32/24], description: ops LAN (sw1)}
      - {name: eth2, type: 1000base-t, addresses: [198.51.100.74/26], description: shop LAN (core2)}
  - name: ctl
    site: Harbor Street
    role: Server
    device_type: Linux server
    platform: Debian 13
    description: "the network team's workstation: SSH to the routers, the docs tools"
    primary_ip4: 192.168.0.10/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: eth1, type: 1000base-t, addresses: [192.168.0.10/24], description: ops LAN (sw1)}
  - name: git
    site: Harbor Street
    role: Server
    device_type: Linux server
    platform: Debian 13
    description: "Gitea (netops/network, netops/docs, ops/tracker) and its Actions runner"
    primary_ip4: 192.168.0.11/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: eth1, type: 1000base-t, addresses: [192.168.0.11/24], description: ops LAN (sw1)}
  - name: netbox
    site: Harbor Street
    role: Server
    device_type: Linux server
    platform: Debian 13
    description: "NetBox 4.7: the source of truth these documents come from"
    primary_ip4: 192.168.0.20/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: eth1, type: 1000base-t, addresses: [192.168.0.20/24], description: ops LAN (sw1)}
  - name: pg
    site: Harbor Street
    role: Server
    device_type: Linux server
    platform: Alpine Linux
    description: "PostgreSQL 18: NetBox's database"
    primary_ip4: 192.168.0.21/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: eth1, type: 1000base-t, addresses: [192.168.0.21/24], description: ops LAN (sw1)}
  - name: valkey
    site: Harbor Street
    role: Server
    device_type: Linux server
    platform: Alpine Linux
    description: "Valkey: NetBox's cache and task queue"
    primary_ip4: 192.168.0.22/24
    contacts: [[sam, Operator]]
    interfaces:
      - {name: eth1, type: 1000base-t, addresses: [192.168.0.22/24], description: ops LAN (sw1)}

cables:
  # the routers' and the providers' links
  - {a: [edge1, eth2], b: [isp1, eth1], label: edge1-isp1 circuit}
  - {a: [edge2, eth2], b: [isp2, eth1], label: edge2-isp2 circuit}
  - {a: [edge1, eth3], b: [core1, eth2], label: edge1-core1}
  - {a: [edge2, eth3], b: [core2, eth2], label: edge2-core2}
  - {a: [edge1, eth4], b: [edge2, eth4], label: edge1-edge2}
  - {a: [core1, eth3], b: [core2, eth3], label: core1-core2}
  - {a: [edge2, eth5], b: [core2, eth5], label: edge2-core2 spare (CHG-1001)}
  - {a: [core1, eth4], b: [web1, eth2], label: core1-web1}
  - {a: [core2, eth4], b: [web2, eth2], label: core2-web2}
  # the ops LAN
  - {a: [ctl, eth1], b: [sw1, eth1], label: ctl-sw1}
  - {a: [git, eth1], b: [sw1, eth2], label: git-sw1}
  - {a: [edge1, eth1], b: [sw1, eth3], label: edge1-sw1}
  - {a: [edge2, eth1], b: [sw1, eth4], label: edge2-sw1}
  - {a: [core1, eth1], b: [sw1, eth5], label: core1-sw1}
  - {a: [core2, eth1], b: [sw1, eth6], label: core2-sw1}
  - {a: [web1, eth1], b: [sw1, eth7], label: web1-sw1}
  - {a: [web2, eth1], b: [sw1, eth8], label: web2-sw1}
  - {a: [netbox, eth1], b: [sw1, eth9], label: netbox-sw1}
  - {a: [pg, eth1], b: [sw1, eth10], label: pg-sw1}
  - {a: [valkey, eth1], b: [sw1, eth11], label: valkey-sw1}

prefixes:
  - {prefix: 192.168.0.0/24, status: active, description: "ops LAN: management only, not routed, not in OSPF"}
  - {prefix: 198.51.100.0/24, status: active, description: "Copperleaf's public block, announced to isp1 and isp2"}
  - {prefix: 198.51.100.0/26, status: active, description: "shop LAN Harbor Street (core1, web1)"}
  - {prefix: 198.51.100.64/26, status: active, description: "shop LAN Millbrook (core2, web2)"}
  - {prefix: 10.0.0.0/24, status: container, description: "router links, one /31 each"}
  - {prefix: 10.0.0.0/31, status: active, description: edge1-core1}
  - {prefix: 10.0.0.2/31, status: active, description: edge2-core2}
  - {prefix: 10.0.0.4/31, status: active, description: core1-core2}
  - {prefix: 10.0.0.6/31, status: active, description: edge1-edge2}
  - {prefix: 10.255.0.0/24, status: container, description: "router loopbacks, one /32 each"}
  - {prefix: 100.64.1.0/31, status: active, description: "edge1-isp1 circuit (isp1's addresses)"}
  - {prefix: 100.64.2.0/31, status: active, description: "edge2-isp2 circuit (isp2's addresses)"}

services:
  - name: shop
    device: web1
    protocol: tcp
    ports: [80]
    description: "Copperleaf's online shop: / and /healthz, on web1 (the shop is up when web1 or web2 answers)"
    depends_on: [core1, core2, edge1, edge2]
    contacts: [[priya, Owner], [sam, Operator]]
  - name: shop
    device: web2
    protocol: tcp
    ports: [80]
    description: "Copperleaf's online shop: / and /healthz, on web2 (the shop is up when web1 or web2 answers)"
    depends_on: [core1, core2, edge1, edge2]
    contacts: [[priya, Owner], [sam, Operator]]
  - name: netbox
    device: netbox
    protocol: tcp
    ports: [80]
    description: "NetBox's web interface and REST API"
    depends_on: [pg, valkey, sw1]
    contacts: [[sam, Owner]]
  - name: gitea
    device: git
    protocol: tcp
    ports: [3000]
    description: "Gitea: the team's repositories, the ops tracker and the Actions runner"
    depends_on: [sw1]
    contacts: [[lee, Owner], [sam, Operator]]

journal:
  - {device: core1, kind: warning, comments: "eth5's optic logs errors (CRC). CHG-0931 moves the core1-core2 link to eth3 at both ends. — sam"}
  - {device: core1, kind: success, comments: "CHG-0931 done: the core1-core2 link runs on eth3 at both ends, OSPF up. — sam"}
  - {device: edge1, kind: info, comments: "isp1 circuit id CL-ISP1-0042; their NOC is in the contacts. — lee"}
EOF_COPPERLEAF
chmod 644 /opt/copperleaf/copperleaf-netbox.yml

# SSH: `ssh core2 'show ip ospf neighbor'` logs in as netops with your key and runs that FRR command (netops' login
# shell is vtysh). A test key pair for this lab only; the routers trust its public half.
mkdir -p /root/.ssh && chmod 700 /root/.ssh
install -m 600 /opt/copperleaf/keys/you /root/.ssh/id_ed25519
install -m 644 /opt/copperleaf/keys/you.pub /root/.ssh/id_ed25519.pub
cat > /root/.ssh/config <<'CONF'
Host edge1 edge2 core1 core2
  User netops
  BatchMode yes
  ConnectTimeout 5
  StrictHostKeyChecking accept-new
  LogLevel ERROR
CONF

# NetBox and Gitea: where they are, and test credentials for this lab only. NetBox's token is the superuser admin's,
# made when pyite/netbox-db's database was built (web login admin / netbox-lab-pw); Gitea's login is you / you-lab-pw1.
mkdir -p /root/changes /etc/copperleaf
cat > /etc/copperleaf/env <<'ENV'
# NetBox's address and API token (pynetbox, nb-seed); Gitea's address and your login
export NETBOX_URL=http://netbox
export NETBOX_TOKEN=nbt_pyitelabkey1.pyitelabtoken0123456789abcdefghijklmnopq
export GITEA_URL=http://git:3000
export GITEA_USER=you
ENV
grep -q copperleaf/env /root/.bashrc 2>/dev/null || echo '. /etc/copperleaf/env' >> /root/.bashrc
git config --global user.name you
git config --global user.email you@copperleaf.test
git config --global init.defaultBranch main
git config --global credential.helper store
printf 'http://you:you-lab-pw1@git:3000\n' > /root/.git-credentials; chmod 600 /root/.git-credentials

# the team's tools, on the PATH under their own names
for t in chg chg-check chg-watch pr nb-seed; do ln -sf /opt/copperleaf/tools/$t /usr/local/bin/$t; done

# probe-history: what the customers saw, every second, into /var/log/probe-history.jsonl (chg-watch and chg-check
# read it)
cat > /etc/systemd/system/probe-history.service <<'UNIT'
[Unit]
Description=probe-history: the customers' probe results, every second (lab module ops-change)
[Service]
ExecStart=/opt/copperleaf/tools/probe-history
Restart=always
RestartSec=2
UNIT
systemctl daemon-reload
systemctl start probe-history.service

# nb-wait: wait until NetBox has Copperleaf's data (nb-seed wrote /run/pyite-nb-seeded)
cat > /usr/local/bin/nb-wait <<'SH2'
#!/bin/sh
for i in $(seq 1 150); do [ -s /run/pyite-nb-seeded ] && exit 0; sleep 2; done
echo "NetBox has no Copperleaf data yet (nb-seed: /var/log/nb-seed.log)" >&2; exit 1
SH2
chmod 755 /usr/local/bin/nb-wait
rm -f /run/pyite-nb-seeded
systemd-run --quiet --collect --unit nb-seed bash -c '. /etc/copperleaf/env; PYTHONUNBUFFERED=1 /opt/copperleaf/tools/nb-seed /opt/copperleaf/copperleaf-netbox.yml > /var/log/nb-seed.log 2>&1'

# once Gitea answers: your API token (~/.config/gitea/token, for chg and pr) and your clone of netops/network
systemd-run --quiet --collect --unit gitea-login --setenv=HOME=/root bash -c 'mkdir -p /root/.config/gitea
  for i in $(seq 150); do   # Gitea answers and your account exists
    [ -s /root/.config/gitea/token ] && break
    curl -sS --max-time 20 --retry 3 -u you:you-lab-pw1 -H "Content-Type: application/json" -X POST \
      http://git:3000/api/v1/users/you/tokens -d "{\"name\": \"ctl-$(date +%s)\", \"scopes\": [\"write:issue\", \"write:repository\", \"read:user\", \"read:organization\"]}" \
      | jq -r ".sha1 // empty" > /root/.config/gitea/token.new 2>/dev/null || true
    [ -s /root/.config/gitea/token.new ] && mv /root/.config/gitea/token.new /root/.config/gitea/token
    sleep 2
  done
  chmod 600 /root/.config/gitea/token 2>/dev/null || { echo "gitea-login: no token from Gitea after 300 s"; exit 1; }
  T=$(cat /root/.config/gitea/token)
  for i in $(seq 300); do   # git.sh gives netops/network its description last, once the colleagues are watching
    d=$(curl -s --max-time 10 -H "Authorization: token $T" http://git:3000/api/v1/repos/netops/network | jq -r ".description // empty" 2>/dev/null || true)
    [ -n "$d" ] && break; sleep 2
  done
  [ -n "$d" ] || { echo "gitea-login: git.sh never finished (netops/network has no description after 600 s)"; exit 1; }
  echo "gitea-login: token saved, git.sh done"
  [ -d /root/network/.git ] || git clone -q http://git:3000/netops/network.git /root/network'
true
