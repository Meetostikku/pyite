# Task 8: CHG-1009 moved out of CHG-1008's window, priya told, the gate asked again: its check passes
set -euo pipefail
echo "solution: chg-window-standard task8: Task 8: CHG-1009 moved out of CHG-1008's window; the gate's check passes"
for i in $(seq 180); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && break; sleep 1; done
[ -s /root/.config/gitea/token ] || { echo "solution: no Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
T=$(cat /root/.config/gitea/token); A=http://git:3000/api/v1/repos
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$A$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
# check P: the newest state of the pipeline's check on pull request P's head, once it has finished (or "none" after 90 s)
check() {
  local h s; h=$(api GET "/netops/network/pulls/$1" | jq -r .head.sha)
  for i in $(seq 45); do
    s=$(api GET "/netops/network/commits/$h/statuses?limit=50" | jq -r '[.[] | select(.context == "pipeline / check (pull_request)")] | sort_by(-.id) | .[0].status // "none"') || true
    case $s in success|failure|error) break ;; esac; sleep 2
  done
  echo "${s:-none}"
}
D=$(date -u -d tomorrow +%F)
n=$(chg number CHG-1009); [ -n "$n" ] || { echo "solution: no CHG-1009 in ops/tracker (Task 7)"; exit 1; }
b=chg-1009-edge2-eth2
p=$(api GET "/netops/network/pulls?state=open&limit=50" | jq -r --arg b $b '[.[] | select(.head.ref == $b)][0].number // empty')
[ -n "$p" ] || { echo "solution: no open pull request from $b (Task 7)"; exit 1; }
body=$(api GET "/ops/tracker/issues/$n" | jq -r .body)
if grep -q "^$D 03:00-04:00 UTC$" <<<"$body"; then
  f=/root/changes/CHG-1009/request.md
  printf '%s\n' "$body" > $f
  sed -i "/^### Window$/,/^### Plan$/s|^$D 03:00-04:00 UTC$|$D 05:00-06:00 UTC|" $f
  api PATCH "/ops/tracker/issues/$n" -d "$(jq -n --rawfile b $f '{body: $b}')" | jq -r '"#\(.number) edited"'
  chg comment "$n" "Window moved to $D 05:00-06:00 UTC: the first one overlapped CHG-1008, isp2's maintenance on edge2 (02:00-04:00). priya, the approval was for a window outside the busy hours; this one is too."
fi
if [ "$(check "$p")" != success ]; then
  cd /root/network && git fetch -q origin && git switch -q $b && git reset -q --hard origin/$b
  git commit -q --allow-empty -m "Ask the change gate again: CHG-1009's window moved (no file changes)"
  git push -q origin $b
  git switch -q main
  sleep 5
fi
s=$(check "$p"); echo "pull request #$p: check $s"
pr checks "$p"
[ "$s" = success ] || { echo "solution: the check on #$p is $s after the window moved (pr runs 2, pr log JOB)"; exit 1; }
