#!/bin/sh
# Reference solution, task 3: the timeline rows declared mitigated impact-end resolved of postmortems/CHG-1014.md, each time read from its own record
# (pm-check sources prints what each record holds; the workbook shows the commands that read each one by hand),
# written in UTC and pushed to netops/ops main as you.
echo "solution: pm-review-timeline, task 3/3 (mon.sh on mon)"
set -eu
python3 - declared mitigated impact-end resolved <<'PY'
import base64, json, subprocess, sys, time, urllib.request
G = "http://192.168.0.11:3000/api/v1/repos/netops/ops"
AUTH = "Basic " + base64.b64encode(b"you:you-lab-pw1").decode()   # the lab's test account for you
SRC = {"merged": "Git history: the merge commit of netops/network#1 (git log --format=%cI)",
       "deployed": "Loki: edge1's netapply line 'applied commit' (edge1's local time, UTC-6)",
       "impact-start": "Prometheus: cust1's shop probe, first 0",
       "alert": "Alertmanager's log on mon: Notify success, receiver pager",
       "page": "the pager's log on mon: send, step 0",
       "ack": "the pager's log on mon: ack",
       "declared": "Gitea: the incident issue's created_at",
       "mitigated": "Loki: edge1's 'applied commit' of the revert",
       "impact-end": "Prometheus: cust1's shop probe, first 1 after the revert",
       "resolved": "Gitea: the incident issue's closed_at"}


def req(method, path, body=None):
    r = urllib.request.Request(G + path, method=method, data=json.dumps(body).encode() if body else None,
                               headers={"Authorization": AUTH, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(r, timeout=15) as f:
            return json.loads(f.read().decode() or "null")
    except urllib.error.HTTPError as e:
        if e.code == 404:
            return None
        raise


for _ in range(400):   # the replay opens the postmortem issue last
    if req("GET", "/issues?type=issues&state=all&labels=postmortem"):
        break
    time.sleep(2)
else:
    raise SystemExit("solution: gave up waiting for the lab (the replay or the seed) after the loop's limit; see its log")
times = {}
for line in subprocess.run(["pm-check", "sources"], capture_output=True, text=True).stdout.splitlines():
    k, d, t = line.split()
    times[k] = d + " " + t[:8]


def filled(text):   # the timeline rows that have a time
    return {c[0] for c in ([x.strip() for x in l.strip().strip("|").split("|")] for l in text.splitlines())
            if len(c) >= 4 and c[0] in SRC and c[1][:2] == "20"}


for attempt in range(5):   # one read for the text and its sha; the write is checked by reading it back
  mine = req("GET", "/contents/postmortems/CHG-1014.md")
  f = mine or req("GET", "/contents/postmortems/TEMPLATE.md")
  text = base64.b64decode(f["content"]).decode()
  want = filled(text) | set(sys.argv[1:])
  out = []
  for line in text.splitlines():
      cells = [c.strip() for c in line.strip().strip("|").split("|")]
      if len(cells) >= 4 and cells[0] in sys.argv[1:]:
          line = f"| {cells[0]} | {times[cells[0]]} | {cells[2]} | {SRC[cells[0]]} |"
      out.append(line)
  text = "\n".join(out).replace("# Postmortem: <what users saw> (<CHG or incident id>)",
                                "# Postmortem: the shop down for customers behind isp1 (CHG-1014)") + "\n"
  body = {"content": base64.b64encode(text.encode()).decode(), "branch": "main",
          "message": "postmortems/CHG-1014: timeline " + ", ".join(sys.argv[1:])}
  try:
      if mine:
          req("PUT", "/contents/postmortems/CHG-1014.md", dict(body, sha=mine["sha"]))
      else:
          req("POST", "/contents/postmortems/CHG-1014.md", body)
  except urllib.error.HTTPError as e:   # 409/422: the file changed under us; read it again
      print(f"solution: write refused (HTTP {e.code}), reading the file again", file=sys.stderr)
  time.sleep(1)
  back = req("GET", "/contents/postmortems/CHG-1014.md")
  if back and want <= filled(base64.b64decode(back["content"]).decode()):
      break
  print(f"solution: rows {sorted(want)} not all in the file yet (attempt {attempt + 1}/5)", file=sys.stderr)
else:
  raise SystemExit("solution: the timeline rows did not stay in postmortems/CHG-1014.md after 5 writes")
print("timeline:", ", ".join(f"{k} {times[k]}" for k in sys.argv[1:]))
PY
