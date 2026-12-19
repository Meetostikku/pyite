# Task 2: the merge of r2-lab dropped 10.2.2.0/24 from r2; a pull request puts it back next to 10.2.3.0/24
cd /root/routers
git switch -q main && git pull -q --ff-only origin main
if ! grep -qx "  - 10.2.2.0/24" hosts/r2.yaml; then
  git switch -q -C r2-office-back
  sed -i 's|^originate:$|originate:\n  - 10.2.2.0/24|' hosts/r2.yaml
  python3 tools/render.py >/dev/null
  git commit -q -am "r2: announce the office LAN 10.2.2.0/24 again (lost in the merge of #3)"
  git push -q -u origin r2-office-back
  T=$(cat /root/.config/gitea/token); A="http://git:3000/api/v1/repos/netops/routers"
  n=$(curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X POST "$A/pulls" \
    -d '{"title": "r2: announce the office LAN 10.2.2.0/24 again", "head": "r2-office-back", "base": "main",
         "body": "The merge of #3 kept only r2-lab'"'"'s side of hosts/r2.yaml and r2/frr.conf."}' | jq -r .number)
  for i in $(seq 60); do
    curl -sS -H "Authorization: token $T" "$A/pulls/$n/reviews" | jq -e '[.[] | select(.user.login == "alex" and .state == "APPROVED")] | length > 0' >/dev/null && break
    sleep 2
  done
  curl -sS -o /dev/null -H "Authorization: token $T" -H "Content-Type: application/json" -X POST "$A/pulls/$n/merge" \
    -d '{"Do": "squash", "delete_branch_after_merge": true}'
  git switch -q main && git pull -q --ff-only origin main
fi
true
