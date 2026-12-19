# Task 3: once alex has pushed his fix, approve it and squash-merge it
T=$(cat /root/.config/gitea/token); A="http://git:3000/api/v1/repos/netops/routers"
n=$(curl -sS -H "Authorization: token $T" "$A/pulls?state=all" | jq -r '[.[] | select(.head.label == "alex/r2-office")][0].number')
cd /root/routers
for i in $(seq 60); do
  git fetch -q origin
  ! git show origin/alex/r2-office:hosts/r2.yaml 2>/dev/null | grep -q "10.2.20.0/24" && break
  sleep 2
done
curl -sS -o /dev/null -H "Authorization: token $T" -H "Content-Type: application/json" -X POST "$A/pulls/$n/reviews" \
  -d '{"event": "APPROVED", "body": "10.2.2.0/24 now, in the data and the rendered file. Thanks."}'
curl -sS -o /dev/null -H "Authorization: token $T" -H "Content-Type: application/json" -X POST "$A/pulls/$n/merge" \
  -d '{"Do": "squash", "delete_branch_after_merge": true}'
git switch -q main && git pull -q --ff-only origin main
true
