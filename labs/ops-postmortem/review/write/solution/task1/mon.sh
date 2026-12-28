#!/bin/sh
# Reference solution, task 1 of pm-review-write: the postmortem's sections as a reviewer would write them, at stage 1
# (1: every section filled, sam's draft still in Contributing factors and What went wrong; 2: the contributing
# factors, each tied to its timeline key; 3: no blaming language left). Pushed to netops/ops main as you.
echo "solution: pm-review-write, task 1/3 (mon.sh on mon)"
set -eu
STAGE=1 python3 - <<'PY'
import base64, datetime as dt, json, os, re, subprocess, time, urllib.request
G = "http://192.168.0.11:3000/api/v1/repos/netops/ops"
AUTH = "Basic " + base64.b64encode(b"you:you-lab-pw1").decode()   # the lab's test account for you
stage = int(os.environ["STAGE"])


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


for _ in range(400):
    pm = req("GET", "/issues?type=issues&state=all&labels=postmortem")
    if pm:
        break
    time.sleep(2)
else:
    raise SystemExit("solution: gave up waiting for the lab (the replay or the seed) after the loop's limit; see its log")
inc = req("GET", "/issues?type=issues&state=all&labels=incident&q=isp1")[0]["number"]
t = {}
for line in subprocess.run(["pm-check", "sources"], capture_output=True, text=True).stdout.splitlines():
    k, d, h = line.split()
    t[k] = dt.datetime.fromisoformat(d + "T" + h)
mins = lambda a, b: round((t[b] - t[a]).total_seconds() / 60, 1)
f = req("GET", "/contents/postmortems/CHG-1014.md")
text = base64.b64decode(f["content"]).decode()
S = {
 "Summary": f"CHG-1014 added a discard route on edge1 for 203.0.113.0/24, isp1's customer network, where one scanner's "
            f"address (a /32) was meant. For {mins('impact-start', 'impact-end')} minutes customers behind isp1 could not "
            f"load the shop; customers behind isp2 saw nothing. Reverting the change brought them back.",
 "Impact": f"Every probe from cust1 (behind isp1) to the shop failed from {t['impact-start']:%H:%M:%S} to "
           f"{t['impact-end']:%H:%M:%S} UTC, {mins('impact-start', 'impact-end')} minutes. cust2 (behind isp2) "
           f"answered throughout.",
 "Trigger": "The deploy of CHG-1014 (netops/network#1) to edge1: `ip route 203.0.113.0/24 blackhole`.",
 "Detection": f"The alert ShopDownFromCustomer for cust1 paged {mins('impact-start', 'page')} minutes after the "
              f"first failed probe. None of the change's own checks noticed.",
 "Resolution": f"We reverted CHG-1014 through the normal path (pull request, deploy) before knowing more than "
               f"that the change was the only one in the window; cust1 recovered {mins('declared', 'impact-end')} "
               f"minutes after the incident was declared.",
 "What went well": "- The alert on cust1's probe paged the on-call engineer without anyone reporting it.\n"
                   "- The revert path was the normal one and needed no new access.",
 "Where we got lucky": "- It happened to a customer probe we already had; a provider with no probe would have "
                       "been found by customers' emails.\n- The change was the only one in the window.",
 "Action items": "- detect: probe from cust1 in the pre-check, post-check and rollback trigger (owner you)\n"
                 "- prevent: a check that refuses a route to a prefix we don't own (owner sam)\n"
                 "- process: no changes to the edges during peak shopping hours (owner lee)",
}
DRAFT = ("> Root cause: human error. The engineer who pushed the change typed /24 instead of /32.")
WRONG_1 = "- sam should have checked from both ISPs, and jo should have caught the mask in review."
WRONG_3 = ("- No check covered isp1's customers, so the change looked healthy to every check while they were down.\n"
           "- The review showed one line and had no way to compare the prefix with the change's intent.")
CF = ("- No pre-check or post-check probed from isp1's customers: both used cust2 only, and passed. (timeline: deployed)\n"
      "- The rollback trigger watched cust2's probe only, so it stayed quiet while cust1 failed. (timeline: impact-start)\n"
      "- The change was merged at 21:40 shop time, in peak shopping hours, with no rule keeping changes out of them. (timeline: merged)\n"
      "- The review showed a one-line static route; nothing compares a prefix with what the change says it does, "
      "or with the prefixes Copperleaf owns. (timeline: merged)")
S["Contributing factors"] = DRAFT if stage == 1 else CF
S["What went wrong"] = WRONG_1 if stage < 3 else WRONG_3
for name, body in S.items():
    text = re.sub(rf"(^## {re.escape(name)}\s*\n)(.*?)(?=^## |\Z)", lambda m: m.group(1) + "\n" + body + "\n\n",
                  text, count=1, flags=re.M | re.S)
text = re.sub(r"<!--.*?-->\n?", "", text, flags=re.S)
text = text.replace("**Incident:** netops/ops#<n>  **Postmortem issue:** netops/ops#<n>  **Owner:** <name>  **Status:** draft",
                    f"**Incident:** netops/ops#{inc}  **Postmortem issue:** netops/ops#{pm[0]['number']}  **Owner:** you  **Status:** draft")
text = re.sub(r"\n{3,}", "\n\n", text)
req("PUT", "/contents/postmortems/CHG-1014.md", {"content": base64.b64encode(text.encode()).decode(), "branch": "main",
    "sha": f["sha"], "message": f"postmortems/CHG-1014: sections, stage {stage}"})
print(f"postmortem written, stage {stage}")
PY
