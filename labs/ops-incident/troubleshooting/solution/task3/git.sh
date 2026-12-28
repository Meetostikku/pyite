# Ticket 3: the incident form lost its label list last night, so INC #4 has no label incident and every bot rule
# (labels: [incident]) skips it. Put the label back in the form, label INC #4, and ask sam again. Safe to run twice.
echo "solution: ticket 3: start"
echo "solution: bots on git: $(systemctl is-active pyite-bots)"; systemctl is-active --quiet pyite-bots || { echo "solution: pyite-bots is not running (journalctl -u pyite-bots)"; exit 1; }
T=$(cat /root/.gitea-you-token)
api() { m=$1; p=$2; shift 2; curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "http://127.0.0.1:3000/api/v1/repos/ops/tracker$p" "$@"; }
f=.gitea/ISSUE_TEMPLATE/incident.yaml
cur=$(api GET "/contents/$f")
if ! printf '%s' "$cur" | jq -r .content | base64 -d | grep -Eq '^labels:.*incident'; then
  new=$(printf '%s' "$cur" | jq -r .content | base64 -d | sed 's/^labels: .*/labels: ["incident"]/' | base64 -w0)
  api PUT "/contents/$f" -d "$(jq -n --arg c "$new" --arg s "$(printf '%s' "$cur" | jq -r .sha)" \
    '{content: $c, sha: $s, message: "Incident form: label new incidents incident again (the bots watch it)"}')" -o /dev/null
fi
id=$(api GET /labels | jq '[.[] | select(.name == "incident") | .id]')
api POST /issues/4/labels -d "{\"labels\": $id}" -o /dev/null
api GET "/issues/4/comments?limit=50" | jq -e 'any(.[]; .user.login == "sam")' >/dev/null ||
  api POST /issues/4/comments -d '{"body": "/ask sam status"}' -o /dev/null
sleep 20
echo "solution: ticket 3: done"
