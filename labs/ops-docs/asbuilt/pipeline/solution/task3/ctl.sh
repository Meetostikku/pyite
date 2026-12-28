# Task 3: the pipeline on a clock (on.schedule) and a ticket for a red run (a last step, if: failure()); the push
# starts a run while NetBox still differs from the network, so it fails and ci opens the drift ticket in ops/tracker
set -eu
. /root/docs/env
echo "solution: Task 3, step 1/3, .gitea/workflows/docs.yaml with a schedule and a ticket step"
cd /root/netops-docs && git pull -q --rebase
cat > .gitea/workflows/docs.yaml <<'YAML'
# The docs pipeline: ask the network, compare it with NetBox, and publish the docs from NetBox when they agree.
name: docs
on:
  push:
    branches: [main]
    paths-ignore: ["site/**", "discovery/**"]   # its own commits don't start it again
  workflow_dispatch:
  schedule:
    - cron: "*/15 * * * *"   # every 15 minutes (UTC): an edit in NetBox pushes nothing, so the clock asks too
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
      - name: Ticket the drift
        if: failure()
        env:
          CI_TOKEN: ${{ secrets.CI_TOKEN }}
          RUN: ${{ github.run_number }}
          EVENT: ${{ github.event_name }}
        run: |
          api=http://git:3000/api/v1/repos/ops/tracker
          title="Docs drift: NetBox and the network differ"
          body="Run $RUN of netops/docs ($EVENT) failed, so nothing was published. If its red step is NetBox against the network, that step's log lists each difference: http://git:3000/netops/docs/actions/runs/$RUN"
          n=$(curl -sS -H "Authorization: token $CI_TOKEN" "$api/issues?state=open&type=issues&limit=50" \
                | jq -r --arg t "$title" '[.[] | select(.title == $t)][0].number // empty')
          if [ -n "$n" ]; then
            curl -sS -o /dev/null -H "Authorization: token $CI_TOKEN" -H 'Content-Type: application/json' \
              -X POST "$api/issues/$n/comments" -d "$(jq -n --arg b "$body" '{body: $b}')"
            echo "ops/tracker#$n: run $RUN added to the open drift ticket"
          else
            n=$(curl -sS -H "Authorization: token $CI_TOKEN" -H 'Content-Type: application/json' \
                  -X POST "$api/issues" -d "$(jq -n --arg t "$title" --arg b "$body" '{title: $t, body: $b}')" | jq -r .number)
            echo "ops/tracker#$n: drift ticket opened for run $RUN"
          fi
YAML
git add .gitea/workflows/docs.yaml
git diff --cached --quiet || git commit -q -m "The docs pipeline: every 15 minutes too, and a ticket when a run fails"
newest() { r=$(gitea-api GET "/repos/netops/docs/actions/runs?limit=1") || return 1; echo "$r" | jq -r '.workflow_runs[0].id // 0'; }
before=$(newest)
echo "solution: Task 3, step 2/3, push (a changed workflow starts a run; otherwise start one)"
git push -q origin main
sleep 10
now=$(newest)
[ "$now" -gt "$before" ] || gitea-api POST /repos/netops/docs/actions/workflows/docs.yaml/dispatches '{"ref":"main"}' >/dev/null
echo "solution: Task 3, step 3/3, the run (it must fail: NetBox still calls edge1-edge2 planned)"
rc=0; docs-wait-run "$before" 80 || rc=$?
[ "$rc" -ne 0 ]
