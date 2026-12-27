# Task 1: the docs pipeline: a workflow in netops/docs that collects, reconciles, generates and publishes site/,
# with NetBox's token as the Actions secret NETBOX_TOKEN; then a run, which must succeed
set -eu
. /root/docs/env
echo "solution: Task 1, step 1/4, the Actions secret NETBOX_TOKEN"
gitea-api PUT /repos/netops/docs/actions/secrets/NETBOX_TOKEN "$(jq -n --arg d "$NETBOX_TOKEN" '{data: $d}')" >/dev/null
echo "solution: Task 1, step 2/4, .gitea/workflows/docs.yaml"
[ -d /root/netops-docs/.git ] || git clone -q http://git:3000/netops/docs.git /root/netops-docs
cd /root/netops-docs && git pull -q --rebase
mkdir -p .gitea/workflows
cat > .gitea/workflows/docs.yaml <<'YAML'
# The docs pipeline: ask the network, compare it with NetBox, and publish the docs from NetBox when they agree.
name: docs
on:
  push:
    branches: [main]
    paths-ignore: ["site/**", "discovery/**"]   # its own commits don't start it again
  workflow_dispatch:
jobs:
  docs:
    runs-on: pyite
    env:
      NETBOX_URL: http://netbox
      NETBOX_TOKEN: ${{ secrets.NETBOX_TOKEN }}
    steps:
      - name: Check out netops/docs
        run: git clone -q "http://ci:${{ secrets.CI_TOKEN }}@git:3000/netops/docs.git" docs
      - name: Discovery
        run: cd docs && tools/docs-collect -o discovery.json
      - name: NetBox against the network
        run: cd docs && tools/docs-reconcile discovery.json
      - name: Generate the docs from NetBox
        run: cd docs && tools/docs-generate -o site --discovery discovery.json
      - name: Publish
        run: |
          cd docs
          git config user.name ci && git config user.email ci@copperleaf.test
          git add site
          git diff --cached --quiet || git commit -q -m "docs: published from NetBox by run ${{ github.run_number }}"
          git push -q origin main
YAML
git add .gitea/workflows/docs.yaml
git diff --cached --quiet || git commit -q -m "The docs pipeline: discovery, reconcile, generate, publish"
newest() { r=$(gitea-api GET "/repos/netops/docs/actions/runs?limit=1") || return 1; echo "$r" | jq -r '.workflow_runs[0].id // 0'; }
before=$(newest)
echo "solution: Task 1, step 3/4, push (a changed workflow starts a run; otherwise start one)"
git push -q origin main
sleep 10
now=$(newest)
[ "$now" -gt "$before" ] || gitea-api POST /repos/netops/docs/actions/workflows/docs.yaml/dispatches '{"ref":"main"}' >/dev/null
echo "solution: Task 1, step 4/4, the run (docs-check waits for it if it takes longer)"
rc=0; docs-wait-run "$before" 80 || rc=$?
[ "$rc" -ne 1 ]
