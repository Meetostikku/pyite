# Task 2: the pipeline, linting and rendering every pull request and every push to main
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
git fetch -q origin; git switch -q -C ci origin/main
mkdir -p .gitea/workflows
cat > .gitea/workflows/pipeline.yaml <<'EOF_WF'
# netops/routers' pipeline: Gitea Actions runs it for every pull request and every push to main.
# Only run: steps, so nothing is fetched from outside the lab.
name: pipeline
on:
  pull_request:
  push:
    branches: [main]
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
EOF_WF
ship "A pipeline: lint and render every pull request"
