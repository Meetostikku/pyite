# Task 3: a one-hour window today in UTC, clear of the shop's busy hours (12:00-14:00 America/Chicago); tell priya
set -euo pipefail
echo "solution: chg-window-request task3: Task 3: a one-hour window today in UTC, clear of the shop's busy hours (12:00-14:00 America/Chicago)"
for i in $(seq 180); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && break; sleep 1; done
[ -s /root/.config/gitea/token ] || { echo "solution: no Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
T=$(cat /root/.config/gitea/token); U=http://git:3000/api/v1/repos/ops/tracker
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
num() { api GET "/issues?state=all&type=issues&limit=50" | jq -r --arg p "$1" '[.[] | select(.title | startswith($p))][0].number // empty'; }
section() { python3 - "$@" <<'PY'
import re, sys
p, head, text = sys.argv[1:4]
s = open(p).read()
s2 = re.sub(r"(?ms)^(### " + re.escape(head) + r"\n\n).*?(?=\n\n### |\Z)", lambda m: m.group(1) + text, s, count=1)
open(p, "w").write(s2)
PY
}
n=$(num CHG-1001); D=/root/changes/CHG-1001; mkdir -p $D
[ -n "$n" ] || { echo "solution: no CHG-1001 in ops/tracker (Task 1 opens it)"; exit 1; }
api GET /issues/$n | jq -r .body > $D/request.md
if ! sed -n '/^### Window$/,/^### Plan$/p' $D/request.md | grep -E '[0-9]{1,2}:[0-9]{2}.*UTC' >/dev/null; then
  bs=$(date -u -d 'TZ="America/Chicago" 12:00' +%H); be=$(date -u -d 'TZ="America/Chicago" 14:00' +%H)
  s=$(date -u -d '+1 hour' +%H); e=$(date -u -d '+2 hour' +%H)
  # the hour [s, s+1) overlaps the busy hours [bs, be): start when they end instead
  if [ $((10#$s)) -ge $((10#$bs)) ] && [ $((10#$s)) -lt $((10#$be)) ]; then s=$be; e=$(printf %02d $(( (10#$be + 1) % 24 ))); fi
  W="$(date -u +%F) $s:00-$e:00 UTC"
  section $D/request.md Window "$W"
  api PATCH /issues/$n -d "$(jq -n --rawfile b $D/request.md '{body: $b}')" | jq -r '"#\(.number) edited"'
  api GET "/issues/$n/comments?limit=50" | jq -e 'any(.[]; .user.login == "you" and (.body | startswith("Window:")))' >/dev/null ||
    chg comment $n "Window: $W, outside the busy hours (12:00-14:00 America/Chicago). I'll tell you at go and at the end."
fi
for i in $(seq 30); do api GET /issues/$n | jq -e '[.labels[].name] | index("chg:approved") != null' >/dev/null && break; sleep 3; done
chg show $n | sed -n 1,3p
api GET /issues/$n | jq -e '([.labels[].name] | index("chg:approved") != null)
  and ((.body // "") | split("### Window")[1] // "" | split("###")[0] | test("[0-9]{1,2}:[0-9]{2}.*UTC"))' >/dev/null ||
  { echo "solution: CHG-1001 has no chg:approved after 90 s, or its window is no time in UTC"; exit 1; }
