#!/usr/bin/env python3
"""File and list PYITE issues on the local Gitea from the command line.

The API token lives outside the repo, in ~/.config/pyite/gitea-token (or $PYITE_GITEA_TOKEN).

  scripts/issue.py new "ospf-adjacencies-dr-bdr: DR election text wrong" --label bug,lab-content,sev/3-medium \
      --milestone M1 --body-file /tmp/notes.md
  scripts/issue.py new "..." --label bug,agent-found --body "found in reviews/ospf-adjacencies-dr-bdr.md"
  scripts/issue.py new "notalab-02: ..." --no-lab-check   # a title that starts like a lab id but isn't one
  scripts/issue.py list                 # open issues
  scripts/issue.py list --label bug --state all

A title that starts with a lab id ("basics-dhcp: ...", "tcp-network-conditions Part 6: ...") is checked
against the known lab ids, aliases and series names; an unknown one is refused with a "did you mean".
"""
import argparse
import difflib
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.request

BASE = os.environ.get("PYITE_GITEA_URL", "http://localhost:3000")
REPO = os.environ.get("PYITE_GITEA_REPO", "admin/pyite")
TOKEN_FILE = os.path.expanduser("~/.config/pyite/gitea-token")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# the first word of the text before the first ':', when it is shaped like a lab id (lowercase, with a dash):
# "basics-dhcp: ..." and "route-flap-damping (both versions): ..." are checked; "UI: ..." and "Q64: ..." aren't
LAB_REF_RE = re.compile(r"^\s*([a-z][a-z0-9]*(?:-[a-z0-9]+)+)\b[^:]*:")
_NAMES_PY = ("import json, sys; sys.path.insert(0, sys.argv[1]); from pyite import core\n"
             "n = set()\n"
             "for l in core.all_labs(include_off=True):\n"
             "    n.update([l.id, *(l.data.get('aliases') or [])])\n"
             "    if l.series: n.add(l.series['id'])\n"
             "print(json.dumps(sorted(n)))")


def known_lab_names():
    """Lab ids, aliases and series names, read from labs/ by labctl's own loader (no docker needed).
    labctl needs PyYAML, which the system python3 may lack, so this runs the repo's venv python.
    None if no python here can load the labs."""
    labctl = os.path.join(ROOT, "labctl")
    common = subprocess.run(["git", "-C", ROOT, "rev-parse", "--path-format=absolute", "--git-common-dir"],
                            capture_output=True, text=True).stdout.strip()
    pys = [os.path.join(ROOT, ".venv", "bin", "python"), sys.executable]
    if common:   # a git worktree has no .venv of its own: use the main checkout's
        pys.insert(1, os.path.join(os.path.dirname(common), ".venv", "bin", "python"))
    for py in pys:
        if not os.path.exists(py):
            continue
        r = subprocess.run([py, "-c", _NAMES_PY, labctl], capture_output=True, text=True)
        if r.returncode == 0:
            return set(json.loads(r.stdout))
    return None


def lab_ref_problem(title, names):
    """Why the lab id a title starts with is wrong, or None when it is known (or the title names no lab)."""
    m = LAB_REF_RE.match(title)
    if not m or names is None or m.group(1) in names:
        return None
    ref = m.group(1)
    near = difflib.get_close_matches(ref, sorted(names), n=3, cutoff=0.6) or \
        sorted(n for n in names if n.startswith(ref) or ref.startswith(n))[:3]
    hint = f"; did you mean {' or '.join(near)}?" if near else ""
    return f"'{ref}' is not a lab id, alias or series name{hint} (--no-lab-check files it anyway)"


def token():
    t = os.environ.get("PYITE_GITEA_TOKEN")
    if not t:
        try:
            with open(TOKEN_FILE) as f:
                t = f.read().strip()
        except FileNotFoundError:
            sys.exit(f"no token: set PYITE_GITEA_TOKEN or create {TOKEN_FILE}")
    return t


def api(method, path, body=None):
    req = urllib.request.Request(
        f"{BASE}/api/v1/repos/{REPO}{path}",
        method=method,
        data=json.dumps(body).encode() if body is not None else None,
        headers={"Authorization": f"token {token()}", "Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(req) as r:
            data = r.read()
            return json.loads(data) if data.strip() else None   # some endpoints (PR merge) answer with no body
    except urllib.error.HTTPError as e:
        sys.exit(f"{method} {path}: {e.code} {e.read().decode(errors='replace')}")


def ids_by_name(path, key):
    return {item[key]: item["id"] for item in api("GET", f"{path}?limit=100")}


def cmd_new(a):
    if not a.no_lab_check and LAB_REF_RE.match(a.title):
        names = known_lab_names()
        if names is None:
            print("warning: couldn't load the lab ids to check the title (no python with PyYAML)", file=sys.stderr)
        problem = lab_ref_problem(a.title, names)
        if problem:
            sys.exit(f"title: {problem}")
    body = a.body or ""
    if a.body_file:
        with open(a.body_file) as f:
            body = f.read()
    issue = {"title": a.title, "body": body}
    if a.label:
        known = ids_by_name("/labels", "name")
        wanted = [n.strip() for n in a.label.split(",") if n.strip()]
        missing = [n for n in wanted if n not in known]
        if missing:
            sys.exit(f"unknown label(s): {', '.join(missing)}; known: {', '.join(sorted(known))}")
        issue["labels"] = [known[n] for n in wanted]
    if a.milestone:
        ms = {t: i for t, i in ids_by_name("/milestones", "title").items()
              if t == a.milestone or t.split()[0] == a.milestone}
        if len(ms) != 1:
            sys.exit(f"milestone {a.milestone!r} not found (use M1..M4 or the full title)")
        issue["milestone"] = next(iter(ms.values()))
    r = api("POST", "/issues", issue)
    print(f"#{r['number']} {r['html_url']}")


def cmd_list(a):
    q = f"?state={a.state}&type=issues&limit=50"
    if a.label:
        q += f"&labels={a.label}"
    for i in api("GET", f"/issues{q}"):
        labels = ",".join(l["name"] for l in i["labels"])
        print(f"#{i['number']:<4} {i['state']:<6} {i['title']}  [{labels}]")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    n = sub.add_parser("new", help="file an issue")
    n.add_argument("title")
    n.add_argument("--body", help="issue text (Markdown)")
    n.add_argument("--body-file", help="read issue text from a file")
    n.add_argument("--label", help="comma-separated label names")
    n.add_argument("--milestone", help="M1..M4 or the full milestone title")
    n.add_argument("--no-lab-check", action="store_true", help="don't check a leading lab id against labs/")
    n.set_defaults(func=cmd_new)
    ls = sub.add_parser("list", help="list issues")
    ls.add_argument("--state", default="open", choices=["open", "closed", "all"])
    ls.add_argument("--label", help="comma-separated label names")
    ls.set_defaults(func=cmd_list)
    a = p.parse_args()
    a.func(a)


if __name__ == "__main__":
    main()
