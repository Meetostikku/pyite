# scan1: the security team's scanner. It logs in to srv1 and srv2 over SSH with its own key (a lab test key,
# made for this lab only) and runs OpenSCAP there with oscap-ssh, then keeps the results in /srv/scans.
ip link set eth1 mtu 1500
ip addr add 192.168.1.20/24 dev eth1 2>/dev/null
mkdir -p /root/.ssh && chmod 700 /root/.ssh
cat > /root/.ssh/id_ed25519 <<'KEY'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACBUhJHDjo5KFkZQrICAFD+f6etvStzhE42emMgdsqNIpAAAAKCJPivNiT4r
zQAAAAtzc2gtZWQyNTUxOQAAACBUhJHDjo5KFkZQrICAFD+f6etvStzhE42emMgdsqNIpA
AAAECmJreI6FuogapyzVAZ0uA12bxzJj1hqemXiUCAC5YSYlSEkcOOjkoWRlCsgIAUP5/p
629K3OETjZ6YyB2yo0ikAAAAGXJvb3RAc2NhbjEgKGxhYiB0ZXN0IGtleSkBAgME
-----END OPENSSH PRIVATE KEY-----
KEY
chmod 600 /root/.ssh/id_ed25519
printf 'Host srv1 srv2 192.168.1.10 192.168.1.11\n  User root\n  StrictHostKeyChecking accept-new\n  BatchMode yes\n  ConnectTimeout 5\n' > /root/.ssh/config

# Where the scans go, and a small web server so the HTML reports open in the browser (the lab's "Scan
# reports" page). It listens on the node's loopback only; PYITE's web proxy connects there.
mkdir -p /srv/scans /root/answers
systemctl is-active --quiet scan-reports.service ||
  systemd-run --quiet --unit=scan-reports --property=Restart=always \
    python3 -m http.server 8000 --bind 127.0.0.1 --directory /srv/scans

# oval-findings: the security team's small reader for OVAL results files. For every definition a scan found
# true it prints one line per CVE, tab-separated: host, advisory, the advisory's severity, CVE, and the CVSS
# v3.1 vector the advisory gives for that CVE. Everything comes from the results file itself, which carries
# the definitions it evaluated along with each one's result. Read it: cat /usr/local/bin/oval-findings
cat > /usr/local/bin/oval-findings <<'PY'
#!/usr/bin/python3
"""oval-findings RESULTS.xml...  print host, advisory, severity, CVE, CVSS v3.1 vector (tab-separated)"""
import re, sys
import xml.etree.ElementTree as ET

D = "{http://oval.mitre.org/XMLSchema/oval-definitions-5}"
R = "{http://oval.mitre.org/XMLSchema/oval-results-5}"
if len(sys.argv) < 2:
    sys.exit(__doc__)
for path in sys.argv[1:]:
    root = ET.parse(path).getroot()
    host = root.findtext(f".//{D.replace('definitions', 'system-characteristics')}primary_host_name") or "?"
    true = {d.get("definition_id") for d in root.iter(f"{R}definition") if d.get("result") == "true"}
    for d in root.iter(f"{D}definition"):
        if d.get("id") not in true:
            continue
        md = d.find(f"{D}metadata")
        advisory = re.match(r"\S+?(?=:\s)", md.findtext(f"{D}title")).group(0)
        severity = md.findtext(f"{D}advisory/{D}severity") or "-"
        for c in md.findall(f"{D}advisory/{D}cve"):
            print("\t".join([host, advisory, severity, c.text, c.get("cvss3") or "-"]))
PY
chmod 755 /usr/local/bin/oval-findings

# vuln-check: the helper the labs' checks use. It works out every expected value from the files in the image
# (the OVAL file, the KEV list) and from fresh scans, never from fixed numbers, so the checks hold for any
# snapshot of the data (/opt/pyite/vulndata/SNAPSHOT says which one this image has).
mkdir -p /usr/local/libexec/pyite
cat > /usr/local/libexec/pyite/vuln-check <<'PY'
#!/usr/bin/python3
"""vuln-check scan HOST FILE | true-list HOST FILE ANSWERS | findings FILE OUT... | kev FINDINGS ANSWER |
   score ANSWER | ranking CSV | rescan HOST BEFORE AFTER | report REPORT | exceptions CSV"""
import csv, datetime, json, re, subprocess, sys, tempfile, os
import xml.etree.ElementTree as ET

OVAL = "/opt/pyite/vulndata/org.almalinux.alsa-10.xml"
KEV = "/opt/pyite/vulndata/known_exploited_vulnerabilities.json"
D = "{http://oval.mitre.org/XMLSchema/oval-definitions-5}"
R = "{http://oval.mitre.org/XMLSchema/oval-results-5}"
S = "{http://oval.mitre.org/XMLSchema/oval-system-characteristics-5}"
EXPOSURE = {"srv1": "internet", "srv2": "internal"}
# the two advisories the lab is built around: true with the old packages, fixed by the mirror's versions
PATCHED = ["ALSA-2025:11537", "ALSA-2025:11533"]


def say(ok, why=""):
    print("correct" if ok else f"not yet{': ' + why if why else ''}")
    sys.exit(0)


def results(path):
    """(host, {advisory: [(cve, vector), ...]} for the true definitions) from an OVAL results file"""
    try:
        root = ET.parse(path).getroot()
    except (OSError, ET.ParseError):
        return None, None
    if not root.tag.endswith("oval_results"):
        return None, None
    host = root.findtext(f".//{S}primary_host_name")
    true = {d.get("definition_id") for d in root.iter(f"{R}definition") if d.get("result") == "true"}
    out = {}
    for d in root.iter(f"{D}definition"):
        if d.get("id") in true:
            md = d.find(f"{D}metadata")
            adv = re.match(r"\S+?(?=:\s)", md.findtext(f"{D}title")).group(0)
            out[adv] = [(c.text, c.get("cvss3") or "-") for c in md.findall(f"{D}advisory/{D}cve")]
    return host, out


def fresh(host):
    with tempfile.TemporaryDirectory() as t:
        f = os.path.join(t, "r.xml")
        subprocess.run(["oscap-ssh", f"root@{host}", "22", "oval", "eval", "--results", f, OVAL],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=120)
        return results(f)[1]


def kev():
    return {v["cveID"] for v in json.load(open(KEV))["vulnerabilities"]}


def score(vector):
    from cvss import CVSS3
    return float(CVSS3(vector).base_score)


def lines(path):
    try:
        return [l.strip() for l in open(path) if l.strip()]
    except OSError:
        return []


def main(a):
    cmd = a[0]
    if cmd == "scan":                                   # FILE is a results file of HOST that matches a fresh scan
        host, got = results(a[2])
        if got is None:
            say(False, f"{a[2]} is not an OVAL results file")
        if host != a[1]:
            say(False, f"{a[2]} is a scan of {host}, not {a[1]}")
        want = fresh(a[1])
        say(want is not None and set(got) == set(want),
            f"{len(got)} true definitions in the file, {len(want or ())} in a scan of {a[1]} now")
    if cmd == "true-list":                              # ANSWERS lists exactly the advisories true in FILE
        host, got = results(a[2])
        if not got:
            say(False, f"no results for {a[1]}")
        ans = {l.split()[0] for l in lines(a[3])}
        say(ans == set(got), f"{len(ans & set(got))} of {len(got)} advisories, {len(ans - set(got))} extra")
    if cmd == "findings":                               # OUT holds one line per CVE of every true definition
        want = set()
        for f in a[1:-1]:
            host, got = results(f)
            for adv, cves in (got or {}).items():
                want |= {(host, adv, c, v) for c, v in cves}
        have = {tuple(l.split("\t")[i] for i in (0, 1, 3, 4)) for l in lines(a[-1]) if l.count("\t") >= 4}
        say(want and have == want, f"{len(have & want)} of {len(want)} lines")
    if cmd == "kev":                                    # ANSWER: the findings lines whose CVE is on the KEV list
        k = kev()
        want = {l for l in lines(a[1]) if l.count("\t") >= 4 and l.split("\t")[3] in k}
        have = set(lines(a[2]))
        say(want and have == want, f"{len(have & want)} of {len(want)} lines, {len(have - want)} extra")
    if cmd == "score":                                  # ANSWER: the base score of CVE-2025-48384's vector
        vecs = {v for l in lines("/root/findings.tsv") if l.count("\t") >= 4
                for c, v in [l.split("\t")[3:5]] if c == "CVE-2025-48384"}
        if len(vecs) != 1:
            say(False, "no vector for CVE-2025-48384 in /root/findings.tsv")
        want = score(vecs.pop())
        got = re.findall(r"\d+(?:\.\d+)?", " ".join(lines(a[1])))
        say(got and float(got[0]) == want, "")
    if cmd == "ranking":
        k, rows = kev(), []
        want = {}
        for h in EXPOSURE:
            host, got = results(f"/srv/scans/{h}-1.xml")
            for adv, cves in (got or {}).items():
                want[(h, adv)] = cves
        try:
            rows = [r for r in csv.reader(open(a[1])) if r and r[0] != "host"]
        except OSError:
            say(False, f"no {a[1]}")
        if any(len(r) != 7 for r in rows):
            say(False, "every row needs 7 fields: host,advisory,cve,kev,exposure,score,vector")
        pairs = [(r[0], r[1]) for r in rows]
        if len(set(pairs)) != len(pairs) or set(pairs) != set(want):
            say(False, f"{len(set(pairs) & set(want))} of {len(want)} host and advisory pairs, once each")
        keys = []
        for h, adv, cve, kv, exp, sc, vec in rows:
            cves = dict(want[(h, adv)])
            if cve not in cves or vec != cves[cve]:
                say(False, f"{h} {adv}: {cve} with that vector is not in the advisory")
            if (kv == "yes") != (cve in k):
                say(False, f"{h} {adv}: the kev column for {cve}")
            if exp != EXPOSURE[h]:
                say(False, f"{h} {adv}: exposure")
            s = -1.0 if vec == "-" else None            # a CVE the advisory gives no vector for: score "-"
            if s is None:
                try:
                    s = score(vec)
                except Exception:
                    say(False, f"{h} {adv}: {vec} is not a CVSS v3.1 vector")
            try:
                ok = (sc.strip() == "-") if s < 0 else float(sc) == s
            except ValueError:
                ok = False
            if not ok:
                say(False, f"{h} {adv}: {vec} scores {s}, the row says {sc}")
            on = [c for c in cves if c in k] or list(cves)
            if cve not in on or s < max((score(cves[c]) for c in on if cves[c] != "-"), default=-1.0):
                say(False, f"{h} {adv}: the row should carry the advisory's KEV CVE, else its highest score")
            keys.append((kv == "yes", exp == "internet", s))
        if keys != sorted(keys, reverse=True):
            say(False, "the rows are not in order: KEV first, then internet-facing, then score")
        say(True)
    if cmd == "rescan":                                 # AFTER matches a fresh scan; the two KEV advisories are gone
        hb, before = results(a[2])
        ha, after = results(a[3])
        if after is None or ha != a[1]:
            say(False, f"{a[3]} is not a scan of {a[1]}")
        now = fresh(a[1])
        if now is None or set(now) != set(after):
            say(False, f"{a[3]} doesn't match a scan of {a[1]} now")
        missing = [x for x in PATCHED if x not in (before or {})]
        if missing:
            say(False, f"{a[2]} should have {' '.join(missing)} true: it is not the scan from before the patch")
        left = [x for x in PATCHED if x in after]
        say(not left, f"still true: {' '.join(left)}")
    if cmd == "report":
        text = "\n".join(lines(a[1]))
        for h in EXPOSURE:
            _, b = results(f"/srv/scans/{h}-1.xml")
            _, af = results(f"/srv/scans/{h}-2.xml")
            if b is None or af is None:
                say(False, f"scan files of {h} missing")
            if not re.search(rf"^{h} before {len(b)} after {len(af)}$", text, re.M):
                say(False, f"the counts line for {h}")
            fixed = {l.split()[2] for l in text.splitlines() if l.startswith(f"fixed {h} ")}
            if fixed != set(b) - set(af):
                say(False, f"the fixed lines for {h}")
        say(True)
    if cmd == "exceptions":
        try:
            rows = list(csv.DictReader(open(a[1])))
        except OSError:
            say(False, f"no {a[1]}")
        fields = ["advisory", "host", "reason", "compensating_control", "owner", "review_by"]
        if not rows:
            say(False, "no exception recorded")
        for r in rows:
            if any(not (r.get(f) or "").strip() for f in fields):
                say(False, "every field of every row must be filled in")
            _, af = results(f"/srv/scans/{r['host'].strip()}-2.xml")
            _, bf = results(f"/srv/scans/{r['host'].strip()}-1.xml")
            # normally a finding still open in the rescan; if a rescan has none left, any finding of the first scan
            if af is None or r["advisory"].strip() not in (af or bf or {}):
                say(False, f"{r['advisory']} is not a finding in {r['host']}'s rescan")
            try:
                d = datetime.date.fromisoformat(r["review_by"].strip())
            except ValueError:
                say(False, "review_by must be a date, YYYY-MM-DD")
            if not datetime.date.today() < d <= datetime.date.today() + datetime.timedelta(days=90):
                say(False, "review_by must be in the next 90 days")
        say(True)
    sys.exit(__doc__)


main(sys.argv[1:] or ["?"])
PY
chmod 755 /usr/local/libexec/pyite/vuln-check
true
