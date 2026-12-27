# Task 2: a rollback trigger with a metric, a threshold and a duration; then /ready, until priya has approved
set -euo pipefail
echo "solution: chg-window-request task2: Task 2: a rollback trigger with a metric, a threshold and a duration; then /ready, until priya has a"
for i in $(seq 180); do [ -s /root/.config/gitea/token ] && [ -d /root/network/.git ] && break; sleep 1; done
[ -s /root/.config/gitea/token ] || { echo "solution: no Gitea token on ctl after 180 s (gitea-login: journalctl -u gitea-login)"; exit 1; }
T=$(cat /root/.config/gitea/token); U=http://git:3000/api/v1/repos/ops/tracker
api() {
  local m=$1 p=$2 f c; shift 2; f=$(mktemp)
  if c=$(curl -sS --max-time 20 --retry 3 -o "$f" -w '%{http_code}' -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" "$@") && [ "$c" -lt 400 ]; then cat "$f"; rm -f "$f"; return 0; fi
  echo "solution: $m $p: Gitea answered HTTP ${c:-000}:" >&2; cat "$f" >&2; echo >&2; rm -f "$f"; return 1
}
num() { api GET "/issues?state=all&type=issues&limit=50" | jq -r --arg p "$1" '[.[] | select(.title | startswith($p))][0].number // empty'; }
# section FILE HEADING TEXT: replace the text under "### HEADING" (up to the next heading) with TEXT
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
if ! sed -n '/^### Rollback trigger$/,/^### Rollback plan$/p' $D/request.md | grep '[0-9]' >/dev/null; then
  section $D/request.md "Rollback trigger" "Probe loss over 1 % for 30 s from cust1 or cust2 (chg-watch), or any BGP session to an ISP down (chg-check show)."
  api PATCH /issues/$n -d "$(jq -n --rawfile b $D/request.md '{body: $b}')" | jq -r '"#\(.number) edited"'
fi
approved() { local r; r=$(api GET /issues/$n) || exit 1; jq -e '[.labels[].name] | index("chg:approved") != null' <<<"$r" >/dev/null; }
# priya answers a /ready within about 10 s; a /ready sent before the colleagues' bots first looked at Gitea is never
# seen (pyite-bots skips what was there at its start), so ask again until she has answered
for k in 1 2 3 4 5; do
  approved && break
  if [ $k -gt 1 ] || ! api GET "/issues/$n/comments?limit=50" | jq -e 'any(.[]; .user.login == "you" and (.body | test("^/ready\\s*$"; "m")))' >/dev/null; then
    chg comment $n /ready
  fi
  echo "solution: /ready sent ($k of 5), waiting up to 60 s for priya's chg:approved"
  for i in $(seq 20); do approved && break; sleep 3; done
done
approved || { echo "solution: priya never approved #$n (is pyite-bots running on git? journalctl -u pyite-bots)"; exit 1; }
chg show $n | sed -n 1,3p
api GET /issues/$n | jq -e '(.body // "") | split("### Rollback trigger")[1] // "" | split("###")[0] | test("[0-9]")' >/dev/null ||
  { echo "solution: CHG-1001's rollback trigger names no number"; exit 1; }
api GET "/issues/$n/comments?limit=50" | jq -e 'any(.[]; .user.login == "you" and (.body | test("^/ready\\s*$"; "m")))' >/dev/null ||
  { echo "solution: no /ready of yours on #$n"; exit 1; }
