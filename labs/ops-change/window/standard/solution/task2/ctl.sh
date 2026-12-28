# Task 2: the standard form in ops/tracker, ticket-approved.py accepting chg:standard through the pipeline, CHG-1005 closed
set -euo pipefail
echo "solution: chg-window-standard task2: Task 2: the standard form in ops/tracker, ticket-approved.py accepting chg:standard through the pipe"
for i in $(seq 180); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && break; sleep 1; done
[ -s /root/.config/gitea/token ] || { echo "solution: no Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
T=$(cat /root/.config/gitea/token); G=http://git:3000/api/v1/repos
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$G$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
state() { api GET "/ops/tracker/issues/$1" | jq -r .state; }
has() { local r; r=$(api GET "/ops/tracker/issues/$1") || exit 1; jq -e --arg l "$2" '[.labels[].name] | index($l) != null' <<<"$r" >/dev/null; }
# deployed SHA: wait until the deploy job of commit SHA on main has finished
deployed() {
  case ${1:-null} in null) echo "solution: no merge commit to wait for"; exit 1 ;; esac
  for i in $(seq 90); do
    st=$(api GET "/netops/network/commits/$1/statuses?limit=50" | jq -r '[.[] | select(.context == "pipeline / deploy (push)")] | sort_by(-.id) | .[0].status // "none"') || true
    case $st in success|failure|error) break ;; esac; sleep 3
  done
  [ "$st" = success ] || echo "solution: the deploy of ${1:0:10} ended as ${st:-nothing} (pr runs 2 shows it)"
}
n=$(chg number CHG-1005); [ -n "$n" ] || { echo "solution: no CHG-1005 in ops/tracker (Task 1 opens it)"; exit 1; }
# goal: the form on ops/tracker's main, ticket-approved.py accepting chg:standard on netops/network's main, CHG-1005 closed as done
goal() {
  api GET "/ops/tracker/contents/.gitea/ISSUE_TEMPLATE/standard.yaml?ref=main" | jq -r '.content // empty' | base64 -d | grep 'chg:standard' >/dev/null ||
    { echo "solution: ops/tracker's main has no standard form with chg:standard"; exit 1; }
  api GET "/netops/network/contents/tools/ticket-approved.py?ref=main" | jq -r '.content // empty' | base64 -d | grep 'chg:standard' >/dev/null ||
    { echo "solution: netops/network's main tools/ticket-approved.py doesn't accept chg:standard"; exit 1; }
  api GET "/ops/tracker/issues/$n" | jq -e '.state == "closed" and ([.labels[].name] | index("chg:done") != null)' >/dev/null ||
    { echo "solution: CHG-1005 (#$n) isn't closed with chg:done"; exit 1; }
}
s=$(state "$n")
if [ "$s" = closed ]; then goal; exit 0; fi
cd /root && { [ -d /root/tracker/.git ] || git clone -q http://git:3000/ops/tracker.git; }
cd /root/tracker && git fetch -q origin && git reset -q --hard origin/main
cat > .gitea/ISSUE_TEMPLATE/standard.yaml <<'EOF_FORM'
name: "Standard change: edge drain"
about: "Drain and restore edge1 or edge2 for a provider's maintenance, with the edge-drain workflow. Pre-approved (CHG-1005)."
title: "CHG-"
labels: ["change", "chg:standard"]
body:
  - type: markdown
    attributes:
      value: "Pre-approved as a kind by CHG-1005: run netops/network's edge-drain workflow, dry run first, then drain, verify, restore. Anything else is a normal change."
  - type: dropdown
    id: edge
    attributes:
      label: Edge
      options: ["edge1", "edge2"]
    validations:
      required: true
  - type: textarea
    id: why
    attributes:
      label: Why
      description: The provider's maintenance, with its ticket or notice.
    validations:
      required: true
  - type: input
    id: window
    attributes:
      label: Window
      description: Start and end, in UTC.
    validations:
      required: true
  - type: textarea
    id: trigger
    attributes:
      label: Rollback trigger
      value: "Probe loss over 5 % for 30 s from cust1 or cust2 (chg-watch): restore at once."
    validations:
      required: true
EOF_FORM
git add .gitea/ISSUE_TEMPLATE/standard.yaml
git diff --cached --quiet || { git commit -qm "Standard change form: edge drain (CHG-1005)" && git push -q; }
cd /root/network && git fetch -q origin
if ! git show origin/main:tools/ticket-approved.py | grep 'chg:standard' >/dev/null; then
  p=$(api GET "/netops/network/pulls?state=open&limit=50" | jq -r '[.[] | select(.head.label == "standard-edge-drain")][0].number // empty')
  if [ -z "$p" ]; then
    git switch -q -C standard-edge-drain origin/main
    python3 - <<'PY'
p = "tools/ticket-approved.py"
s = open(p).read()
s = s.replace('if "approved" not in labels:',
              'if "chg:standard" in labels:\n'
              '    print(f"ok: ops/tracker#{n} is a standard change (chg:standard), approved as a kind; run by {actor}")\n'
              '    sys.exit(0)\n'
              'if "approved" not in labels:', 1)
open(p, "w").write(s)
PY
    git commit -qam "edge-drain: a chg:standard ticket is approved as a kind (CHG-1005)"
    git push -q -f -u origin standard-edge-drain
    p=$(pr open "edge-drain: accept standard changes" "$n" | sed -n 's/^#\([0-9]*\) .*/\1/p')
  fi
  pr merge "$p"
  git switch -q main; git fetch -q origin; git reset -q --hard origin/main
  deployed "$(api GET "/netops/network/pulls/$p" | jq -r .merge_commit_sha)"
fi
chg label "$n" add chg:done
chg comment "$n" "Done: the standard form is in ops/tracker and ticket-approved.py accepts chg:standard (deployed). priya, sam: the edge drain is a standard change from now on."
chg close "$n"
goal
