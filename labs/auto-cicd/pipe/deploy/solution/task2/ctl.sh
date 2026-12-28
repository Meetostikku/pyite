# Task 2: the prod branch, protected; the prod deploy token; a prod job
R=/root/routers; for i in $(seq 180); do [ -d $R/.git ] && break; sleep 1; done; cd $R
T=$(cat ~/.config/gitea/token); U=http://git:3000/api/v1/repos/netops/routers
api() { m=$1; p=$2; shift 2; curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" "$@"; }
# ship MESSAGE: commit the change on this branch, push it, open (or reuse) its pull request into main, merge it
ship() {
  b=$(git rev-parse --abbrev-ref HEAD); git add -A
  if ! git diff --cached --quiet; then
    git commit -qm "$1"; git push -q -f -u origin "$b"
    n=$(api GET "/pulls?state=open&limit=50" | jq -r --arg b "$b" '[.[] | select(.head.label == $b)][0].number // empty')
    [ -n "$n" ] || n=$(pr open "$1" | sed -n 's/^#\([0-9]*\).*/\1/p')
    pr merge "$n"
  fi
  git switch -q main; git fetch -q origin; git reset -q --hard origin/main
}
api PUT /actions/secrets/PROD_DEPLOY_TOKEN -d "$(jq -n --arg v "$(sed -n 's/^prod: //p' /root/deploy-tokens.txt)" '{data: $v}')" >/dev/null
git fetch -q origin; git switch -q -C prod-job origin/main
mkdir -p .gitea/workflows
cat > .gitea/workflows/pipeline.yaml <<'EOF_WF'
# netops/routers' pipeline: Gitea Actions runs it for every pull request and every push to main or prod.
# Only run: steps, so nothing is fetched from outside the lab.
name: pipeline
on:
  pull_request:
  push:
    branches: [main, prod]
permissions:
  contents: read
jobs:
  lint:
    runs-on: pyite
    steps:
      - name: Check out the commit under test
        env:
          TOKEN: ${{ gitea.token }}
        run: |
          git init -q .
          git fetch -q "http://ci:${TOKEN}@git:3000/${{ gitea.repository }}.git" "${{ gitea.ref }}"
          git checkout -q --detach "${{ gitea.sha }}"
          git log --oneline -1
      - name: The YAML files are well formed
        run: yamllint -f parsable .
      - name: Every router of both environments renders
        run: python3 tools/render.py staging prod

  validate:
    needs: lint
    runs-on: pyite
    steps:
      - name: Check out the commit under test
        env:
          TOKEN: ${{ gitea.token }}
        run: |
          git init -q .
          git fetch -q "http://ci:${TOKEN}@git:3000/${{ gitea.repository }}.git" "${{ gitea.ref }}"
          git checkout -q --detach "${{ gitea.sha }}"
      - name: Render staging
        run: python3 tools/render.py staging
      - name: FRR on s1 and s2 dry-runs each candidate
        env:
          DEPLOY_TOKEN: ${{ secrets.STAGING_DEPLOY_TOKEN }}
        run: python3 tools/deploy.py staging check
      - name: Keep the plan as an artifact
        run: python3 tools/upload-artifact.py plan build/staging/plan

  staging:
    needs: validate
    if: gitea.event_name == 'push' && gitea.ref == 'refs/heads/main'
    runs-on: pyite
    steps:
      - name: Check out the commit under test
        env:
          TOKEN: ${{ gitea.token }}
        run: |
          git init -q .
          git fetch -q "http://ci:${TOKEN}@git:3000/${{ gitea.repository }}.git" "${{ gitea.ref }}"
          git checkout -q --detach "${{ gitea.sha }}"
      - name: Render staging
        run: python3 tools/render.py staging
      - name: Deploy to s1 and s2
        env:
          DEPLOY_TOKEN: ${{ secrets.STAGING_DEPLOY_TOKEN }}
        run: python3 tools/deploy.py staging apply
      - name: Post-checks on staging
        env:
          DEPLOY_TOKEN: ${{ secrets.STAGING_DEPLOY_TOKEN }}
        run: python3 tools/deploy.py staging verify

  prod:
    needs: validate
    if: gitea.event_name == 'push' && gitea.ref == 'refs/heads/prod'
    runs-on: pyite
    steps:
      - name: Check out the commit under test
        env:
          TOKEN: ${{ gitea.token }}
        run: |
          git init -q .
          git fetch -q "http://ci:${TOKEN}@git:3000/${{ gitea.repository }}.git" "${{ gitea.ref }}"
          git checkout -q --detach "${{ gitea.sha }}"
      - name: Render prod
        run: python3 tools/render.py prod
      - name: Deploy to p1 and p2
        env:
          DEPLOY_TOKEN: ${{ secrets.PROD_DEPLOY_TOKEN }}
        run: python3 tools/deploy.py prod apply
      - name: Post-checks on prod
        env:
          DEPLOY_TOKEN: ${{ secrets.PROD_DEPLOY_TOKEN }}
        run: python3 tools/deploy.py prod verify
EOF_WF
ship "pipeline: deploy prod to p1 and p2"
for i in $(seq 60); do   # main's staging deploy first
  st=$(api GET "/commits/$(api GET /branches/main | jq -r .commit.id)/statuses?limit=50" | jq -r '[.[] | select(.context == "pipeline / staging (push)")] | sort_by(-.id) | .[0].status // "none"')
  [ "$st" = success ] && break; sleep 3
done
api GET /branches/prod | jq -e .name >/dev/null 2>&1 || api POST /branches -d '{"new_branch_name": "prod", "old_ref_name": "main"}' >/dev/null
rule='{"rule_name": "prod", "enable_push": false, "enable_force_push": false, "required_approvals": 1,
  "dismiss_stale_approvals": true, "block_on_rejected_reviews": true,
  "enable_status_check": true, "status_check_contexts": ["pipeline / staging (push)"]}'
api POST /branch_protections -d "$rule" >/dev/null
api PATCH /branch_protections/prod -d "$rule" >/dev/null
