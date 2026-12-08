#!/usr/bin/env python3
"""File and list PYITE issues on the local Gitea from the command line.

The API token lives outside the repo, in ~/.config/pyite/gitea-token (or $PYITE_GITEA_TOKEN).

  scripts/issue.py new "ospf-02: DR election text wrong" --label bug,lab-content,sev/3-medium \
      --milestone M1 --body-file /tmp/notes.md
  scripts/issue.py new "..." --label bug,agent-found --body "found in reviews/ospf-02.md"
  scripts/issue.py list                 # open issues
  scripts/issue.py list --label bug --state all
"""
import argparse
import json
import os
import sys
import urllib.error
import urllib.request

BASE = os.environ.get("PYITE_GITEA_URL", "http://localhost:3000")
REPO = os.environ.get("PYITE_GITEA_REPO", "admin/pyite")
TOKEN_FILE = os.path.expanduser("~/.config/pyite/gitea-token")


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
    n.set_defaults(func=cmd_new)
    ls = sub.add_parser("list", help="list issues")
    ls.add_argument("--state", default="open", choices=["open", "closed", "all"])
    ls.add_argument("--label", help="comma-separated label names")
    ls.set_defaults(func=cmd_list)
    a = p.parse_args()
    a.func(a)


if __name__ == "__main__":
    main()
