#!/usr/bin/env python3
"""Land commits on main through a pull request on the local Gitea (main is protected, user 2026-12-06).

main takes no direct pushes: a change merges only when CI's required checks pass (unit 3.12 and 3.15, lint,
validate, ui; infra/runner/README.md). This pushes the current HEAD to `agent/<topic>`, opens a pull
request into main, and asks Gitea to fast-forward main once the checks pass, so main gets the very same
commits (same SHAs) as the local branch. The token is the one scripts/issue.py uses.

  scripts/pr.py open cloud-labs              # push HEAD to agent/cloud-labs, PR, merge when green
  scripts/pr.py open cloud-labs --no-auto    # PR only; merge it yourself
  scripts/pr.py status                       # open PRs and their checks
"""
import argparse
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from issue import api  # noqa: E402  (same token, same repo)

REMOTE = os.environ.get("PYITE_GITEA_REMOTE", "local")


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True, text=True).stdout.strip()


def cancel_superseded(number, head):
    """Cancel this PR's CI runs for older commits: only the newest push needs testing (user, Dec 6: don't
    queue up work). Each push to a PR branch starts a full run, and the runner would test every one."""
    for st in ("queued", "waiting", "in_progress"):
        for run in (api("GET", f"/actions/runs?status={st}&limit=50") or {}).get("workflow_runs") or []:
            if run["head_sha"] != head and number in [p["number"] for p in run.get("pull_requests") or []]:
                api("POST", f"/actions/runs/{run['id']}/cancel")
                print(f"cancelled CI run {run['id']} ({run['head_sha'][:7]}, superseded)")


def cmd_open(a):
    if not re.fullmatch(r"[a-z0-9][a-z0-9._-]*", a.topic):
        sys.exit("topic: lowercase letters, digits, '.', '_' and '-'")
    branch = f"agent/{a.topic}"
    git("fetch", "-q", REMOTE, "main")
    base = git("rev-parse", f"{REMOTE}/main")
    if git("merge-base", base, "HEAD") != base:
        sys.exit(f"HEAD does not contain {REMOTE}/main ({base[:7]}): rebase onto it first (merges are fast-forward only)")
    commits = git("log", "--format=%h %s", f"{base}..HEAD").splitlines()
    if not commits:
        sys.exit(f"nothing to land: HEAD is {REMOTE}/main")
    git("push", "-q", "--force-with-lease", REMOTE, f"HEAD:refs/heads/{branch}")
    title = git("log", "-1", "--format=%s", "HEAD") if len(commits) == 1 else a.title or f"{a.topic}: {len(commits)} commits"
    body = "\n".join(f"- {c}" for c in commits)
    fixes = sorted(set(re.findall(r"^Fixes #\d+", git("log", "--format=%B", f"{base}..HEAD"), re.M)))
    if fixes:
        body += "\n\n" + "\n".join(fixes)
    open_prs = [p for p in api("GET", "/pulls?state=open&limit=50") if p["head"]["ref"] == branch]
    pr = open_prs[0] if open_prs else api("POST", "/pulls", {"head": branch, "base": "main", "title": title, "body": body})
    print(f"#{pr['number']} {pr['html_url']}")
    if open_prs:
        print("updated the open PR (its merge-when-green request, if any, stays)")
        cancel_superseded(pr["number"], git("rev-parse", "HEAD"))
    elif not a.no_auto:
        api("POST", f"/pulls/{pr['number']}/merge",
            {"Do": "fast-forward-only", "merge_when_checks_succeed": True, "delete_branch_after_merge": True})
        print("main will fast-forward when the required checks pass")


def cmd_status(_a):
    for p in api("GET", "/pulls?state=open&limit=50"):
        sha = p["head"]["sha"]
        st = api("GET", f"/commits/{sha}/status")
        print(f"#{p['number']} {p['head']['ref']}: {st.get('state')}  {p['title']}")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    o = sub.add_parser("open", help="push HEAD to agent/<topic> and open a PR into main")
    o.add_argument("topic")
    o.add_argument("--title")
    o.add_argument("--no-auto", action="store_true", help="don't merge automatically when checks pass")
    o.set_defaults(fn=cmd_open)
    s = sub.add_parser("status", help="open PRs and their combined check state")
    s.set_defaults(fn=cmd_status)
    a = p.parse_args()
    a.fn(a)


if __name__ == "__main__":
    main()
