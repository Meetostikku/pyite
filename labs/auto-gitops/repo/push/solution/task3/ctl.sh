# Task 3: r1 announces the customer prefix 10.1.1.0/24, proposed on branch r1-customer as a pull request
cd /root/routers
git switch -q -C r1-customer main
grep -q "10.1.1.0/24" hosts/r1.yaml || sed -i 's|^originate: \[\]|originate:\n  - 10.1.1.0/24|' hosts/r1.yaml
python3 tools/render.py
git add hosts/r1.yaml r1/frr.conf
git diff --cached --quiet || git commit -q -m "r1: announce the customer prefix 10.1.1.0/24"
git push -u origin r1-customer
T=$(cat /root/.config/gitea/token)
open=$(curl -sS -H "Authorization: token $T" "http://git:3000/api/v1/repos/netops/routers/pulls?state=open" | jq '[.[] | select(.head.label == "r1-customer")] | length')
[ "$open" = 0 ] && curl -sS -o /dev/null -H "Authorization: token $T" -H "Content-Type: application/json" -X POST \
  http://git:3000/api/v1/repos/netops/routers/pulls \
  -d '{"title": "r1: announce the customer prefix 10.1.1.0/24", "head": "r1-customer", "base": "main",
       "body": "A customer behind r1 gets 10.1.1.0/24. r1 routes it to a blackhole for now and announces it to r2."}'
true
