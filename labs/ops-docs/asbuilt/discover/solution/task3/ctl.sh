# Task 3: the discovery file goes into netops/docs (discovery/discovery.json), as a record of what the network said
set -eu
echo "solution: Task 3, discovery/discovery.json committed to netops/docs"
. /root/docs/env
[ -d /root/netops-docs/.git ] || git clone -q http://git:3000/netops/docs.git /root/netops-docs
cd /root/netops-docs && git pull -q --rebase
mkdir -p discovery && cp /root/docs/discovery.json discovery/discovery.json
git add discovery/discovery.json
git diff --cached --quiet || git commit -q -m "Discovery: what the network said on $(jq -r .collected_at discovery/discovery.json)"
git push -q origin main
