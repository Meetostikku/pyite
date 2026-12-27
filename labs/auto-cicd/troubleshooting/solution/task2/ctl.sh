# Ticket 2: the staging job deploys for a push to main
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
# promote: a pull request from main into prod, merged as a fast-forward once alex approved it
promote() {
  for i in $(seq 60); do   # main's staging deploy first
    st=$(api GET "/commits/$(api GET /branches/main | jq -r .commit.id)/statuses?limit=50" | jq -r '[.[] | select(.context == "deploy / staging (push)")] | sort_by(-.id) | .[0].status // "none"')
    [ "$st" = success ] && break; sleep 3
  done
  [ "$(api GET /branches/main | jq -r .commit.id)" = "$(api GET /branches/prod | jq -r .commit.id)" ] && return 0
  n=$(api GET "/pulls?state=open&limit=50" | jq -r '[.[] | select(.head.label == "main" and .base.ref == "prod")][0].number // empty')
  [ -n "$n" ] || n=$(pr promote | sed -n 's/^#\([0-9]*\).*/\1/p')
  pr merge "$n" fast-forward-only
}
git fetch -q origin; git switch -q -C deploy-staging-steps origin/main
sed -i "/^        if: gitea.ref == 'refs\/heads\/master'$/d" .gitea/workflows/deploy.yaml
ship "deploy: staging deploys on a push to main"
for i in $(seq 60); do   # the push run on main deploys to staging
  st=$(api GET "/commits/$(api GET /branches/main | jq -r .commit.id)/statuses?limit=50" | jq -r '[.[] | select(.context == "deploy / staging (push)")] | sort_by(-.id) | .[0].status // "none"')
  [ "$st" = success ] && break; sleep 3
done
