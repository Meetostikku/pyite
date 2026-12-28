# Task 5: merge jo's approved CHG-1003, see web2 fail in chg-check show, open an incident
set -euo pipefail
echo "solution: chg-window-standard task5: Task 5: merge jo's approved CHG-1003, see web2 fail in chg-check show, open an incident"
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
p=$(api GET "/netops/network/pulls?state=all&limit=50" | jq -r '[.[] | select(.head.label == "jo/core2-shop-lan")][0].number // empty')
[ -n "$p" ] || { echo "solution: no pull request from jo/core2-shop-lan in netops/network"; exit 1; }
mg=$(api GET "/netops/network/pulls/$p" | jq -r .merged)
if [ "$mg" != true ]; then
  for i in $(seq 60); do
    s=$(api GET "/netops/network/commits/$(api GET "/netops/network/pulls/$p" | jq -r .head.sha)/statuses?limit=50" | jq -r '[.[] | select(.context == "pipeline / check (pull_request)")] | sort_by(-.id) | .[0].status // "none"') || true
    [ "$s" = success ] && break; sleep 3
  done
  pr merge "$p"
  deployed "$(api GET "/netops/network/pulls/$p" | jq -r .merge_commit_sha)"
fi
k=$(api GET "/ops/tracker/issues?state=all&type=issues&labels=incident&limit=10" | jq length)
if [ "$k" = 0 ]; then
  printf 'Since the merge of CHG-1003 (netops/network #%s), web2 gets no answer from cust1 or cust2 (chg-check show). The shop still answers through web1.\n' "$p" > /root/changes/incident.md
  chg open "Incident: web2 doesn't answer customers" /root/changes/incident.md incident
fi
api GET "/netops/network/pulls?state=closed&limit=50" | jq -e 'any(.[]; .head.label == "jo/core2-shop-lan" and .merged)' >/dev/null ||
  { echo "solution: jo's pull request #$p isn't merged (pr checks $p)"; exit 1; }
api GET "/ops/tracker/issues?state=all&type=issues&labels=incident&limit=10" | jq -e 'length > 0' >/dev/null ||
  { echo "solution: no incident in ops/tracker"; exit 1; }
