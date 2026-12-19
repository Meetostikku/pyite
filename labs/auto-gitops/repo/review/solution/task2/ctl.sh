# Task 2: request changes on alex's pull request, with a comment on the line that has the wrong prefix
T=$(cat /root/.config/gitea/token); A="http://git:3000/api/v1/repos/netops/routers"
for i in $(seq 60); do
  n=$(curl -sS -H "Authorization: token $T" "$A/pulls?state=all" | jq -r '[.[] | select(.head.label == "alex/r2-office")][0].number // empty')
  [ -n "$n" ] && break; sleep 2
done
cd /root/routers && git fetch -q origin
line=$(git show origin/alex/r2-office:hosts/r2.yaml | grep -n "10.2.20.0/24" | cut -d: -f1)
if [ -n "$line" ]; then
  curl -sS -o /dev/null -H "Authorization: token $T" -H "Content-Type: application/json" -X POST "$A/pulls/$n/reviews" \
    -d "{\"event\": \"REQUEST_CHANGES\", \"body\": \"The description says 10.2.2.0/24; the diff adds 10.2.20.0/24.\",
         \"comments\": [{\"path\": \"hosts/r2.yaml\", \"new_position\": $line, \"body\": \"10.2.20.0/24 or 10.2.2.0/24?\"}]}"
fi
true
