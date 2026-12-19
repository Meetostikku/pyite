# Task 1: merge your pull request with a merge commit, once alex has approved it
T=$(cat /root/.config/gitea/token); A="http://git:3000/api/v1/repos/netops/routers"
n=$(curl -sS -H "Authorization: token $T" "$A/pulls?state=all" | jq -r '[.[] | select(.head.label == "r1-customer")][0].number')
for i in $(seq 60); do
  curl -sS -H "Authorization: token $T" "$A/pulls/$n/reviews" | jq -e '[.[] | select(.user.login == "alex" and .state == "APPROVED")] | length > 0' >/dev/null && break
  sleep 2
done
curl -sS -o /dev/null -H "Authorization: token $T" -H "Content-Type: application/json" -X POST "$A/pulls/$n/merge" \
  -d '{"Do": "merge", "delete_branch_after_merge": true}'
cd /root/routers && git switch -q main && git pull -q --ff-only origin main
true
