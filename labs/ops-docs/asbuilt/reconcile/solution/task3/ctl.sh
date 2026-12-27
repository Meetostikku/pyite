# Task 3: NetBox is right about edge2 eth4 (cabled to edge1): fix the router's description through netops/network
set -eu
. /root/docs/env
echo "solution: Task 3, step 1/4, netops/network up to date"
[ -d /root/network/.git ] || git clone -q http://git:3000/netops/network.git /root/network
cd /root/network
git fetch -q origin
git checkout -q -B main origin/main
test -f routers/edge2.conf
if sed -n '/^interface eth4$/,/^!/p' routers/edge2.conf | grep -q "^ description core2$"; then
  echo "solution: Task 3, step 2/4, branch fix-edge2-eth4 and its pull request"
  git checkout -q -B fix-edge2-eth4
  sed -i '/^interface eth4$/,/^!/ s/^ description core2$/ description edge1/' routers/edge2.conf
  git commit -q -am "edge2 eth4: description edge1, as cabled (NetBox; ops/tracker#2)"
  git push -q -f origin fix-edge2-eth4
  pr=$(gitea-api GET "/repos/netops/network/pulls?state=open" | jq -r '[.[] | select(.head.ref == "fix-edge2-eth4")][0].number // empty')
  [ -n "$pr" ] || pr=$(gitea-api POST /repos/netops/network/pulls \
    '{"title":"edge2 eth4: description edge1, as cabled","head":"fix-edge2-eth4","base":"main","body":"docs-reconcile: NetBox and LLDP say edge2 eth4 is cabled to edge1 eth4; the router says core2. ops/tracker#2"}' | jq -r .number)
  echo "solution: Task 3, step 3/4, PR #$pr open; waiting (at most 40 s) for sam's approval (pyite-bots on git)"
  ok=
  for i in $(seq 20); do
    gitea-api GET "/repos/netops/network/pulls/$pr/reviews" | jq -e '.[] | select(.state == "APPROVED")' >/dev/null && { ok=1; break; }
    sleep 2
  done
  [ -n "$ok" ] || { echo "solution: no approval on PR #$pr after 40 s: is pyite-bots running on git (systemctl status pyite-bots)?" >&2; exit 1; }
  gitea-api POST "/repos/netops/network/pulls/$pr/merge" '{"Do":"merge","delete_branch_after_merge":true}' >/dev/null
  git checkout -q main
  git pull -q
fi
echo "solution: Task 3, step 4/4, nw-deploy edge2"
nw-deploy edge2
