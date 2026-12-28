# Task 3: CHG-1020's bake: a clean minute after stage 1, posted on the request
set -euo pipefail
echo "solution: chg-canary task3: CHG-1020's bake: a clean minute after stage 1, posted on the request"
for i in $(seq 180); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && break; sleep 1; done
[ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] || { echo "solution: no Gitea token or /root/network clone on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
T=$(cat /root/.config/gitea/token); G=http://git:3000/api/v1/repos
# api REPO METHOD PATH [CURL-ARGS]: Gitea's reply, or the HTTP code and reply on stderr and return 1
api() {
  local r=$1 m=$2 p=$3 f c; shift 3; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$G/$r$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $r$p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
# stage CHG# FILE: the number of the first merged pull request naming ops/tracker#CHG# whose only file is FILE
# (empty: none); a later one with the same file is its revert
stage() {
  local n
  for n in $(api netops/network GET "/pulls?state=closed&limit=50" | jq -r --arg c "Change: ops/tracker#$1" '[.[] | select(.merged and ((.body // "") | contains($c)))] | sort_by(.merged_at) | .[].number'); do
    [ "$(api netops/network GET "/pulls/$n/files" | jq -r '[.[].filename] | join(",")')" = "$2" ] && { echo "$n"; return 0; }
  done; true
}
# deployed SHA: wait until the deploy job of commit SHA on main has finished
deployed() {
  local st=none
  for i in $(seq 40); do
    st=$(api netops/network GET "/commits/$1/statuses?limit=50" | jq -r '[.[] | select(.context == "pipeline / deploy (push)")] | sort_by(-.id) | .[0].status // "none"') || true
    case $st in success|failure|error) break ;; esac; sleep 3
  done
  [ "$st" = success ] || { echo "solution: the deploy of ${1:0:10} ended as $st (pr runs 2 shows it)"; exit 1; }
}
# ship TITLE CHG#: push this branch, open its pull request naming the change request, merge it once sam approved it
# and the check is green, wait for its deploy
ship() {
  local b pn
  b=$(git rev-parse --abbrev-ref HEAD); git push -q -f -u origin "$b"
  pn=$(api netops/network GET "/pulls?state=open&limit=50" | jq -r --arg b "$b" '[.[] | select(.head.ref == $b)][0].number // empty')
  [ -n "$pn" ] || pn=$(pr open "$1" "$2" | sed -n 's/^#\([0-9]*\) .*/\1/p')
  pr merge "$pn"
  deployed "$(api netops/network GET "/pulls/$pn" | jq -r .merge_commit_sha)"
  git switch -q main; git fetch -q origin; git reset -q --hard origin/main
}
# has ROUTER TEXT: wait up to 60 s until ROUTER's running configuration holds the line TEXT
has() {
  for i in $(seq 30); do ssh -n "$1" 'show running-config' 2>/dev/null | grep -qxF -- "$2" && return 0; sleep 2; done
  echo "solution: $1 doesn't run '$2' after 60 s"; exit 1
}
cd /root/network
api ops/tracker GET "/issues/2/comments?limit=100" | jq -e 'any(.[]; .user.login == "you" and (.body | startswith("Stage 1 bake passed")))' >/dev/null && exit 0
n=$(stage 2 routers/edge1.conf); [ -n "$n" ] || { echo "solution: stage 1 isn't merged (Task 2)"; exit 1; }
m=$(date -d "$(api netops/network GET "/pulls/$n" | jq -r .merged_at)" +%s)
w=$(( m + 62 - $(date +%s) )); [ "$w" -gt 0 ] && sleep "$w"
L=""
for i in $(seq 6); do L=$(chg-watch --once --for 60) && break; L=""; sleep 5; done
[ -n "$L" ] || { echo "solution: chg-watch --once --for 60 never came back clean"; exit 1; }
chg comment 2 "Stage 1 bake passed (60 s, edge1 only): $L. edge1's routes from isp1 carry 64500:1001. Promoting to edge2." >/dev/null
