# Task 4: a minute under the trigger, the post-check, and CHG-1002 closed as rolled back
set -euo pipefail
echo "solution: chg-window-rollback task4: Task 4: a minute under the trigger, the post-check, and CHG-1002 closed as rolled back"
for i in $(seq 180); do [ -s /root/.config/gitea/token ] && break; sleep 1; done
[ -s /root/.config/gitea/token ] || { echo "solution: no Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
c=$(chg number CHG-1002); [ -n "$c" ] || { echo "solution: no CHG-1002 in ops/tracker"; exit 1; }
T=$(cat /root/.config/gitea/token); U=http://git:3000/api/v1/repos/ops/tracker
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
st=$(api GET "/issues/$c" | jq -r .state)
if [ "$st" != closed ]; then
  for i in $(seq 36); do chg-watch --once --for 60 >/dev/null && break; sleep 5; done
  [ -s /root/changes/CHG-1002/post.json ] || chg-check post CHG-1002
  chg label "$c" rm chg:in-progress || true   # it may never have had it
  chg label "$c" add chg:rolled-back
  chg comment "$c" "Rolled back: the post-check matches the pre-check. priya: the shop is back as before. Cause: replies to isp2's customers left by isp1 and crossed its congested peering. The cheaper transit needs a new request."
  chg close "$c"
fi
[ -s /root/changes/CHG-1002/post.json ] || { echo "solution: no post-check (/root/changes/CHG-1002/post.json)"; exit 1; }
api GET "/issues/$c" | jq -e '.state == "closed" and ([.labels[].name] | index("chg:rolled-back") != null) and ([.labels[].name] | index("chg:in-progress") == null)' >/dev/null ||
  { echo "solution: CHG-1002 (#$c) isn't closed with chg:rolled-back and without chg:in-progress"; exit 1; }
