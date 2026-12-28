# Task 2: roll back: revert alex's merge on a branch, let the pipeline take the revert to staging and prod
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
    st=$(api GET "/commits/$(api GET /branches/main | jq -r .commit.id)/statuses?limit=50" | jq -r '[.[] | select(.context == "pipeline / staging (push)")] | sort_by(-.id) | .[0].status // "none"')
    [ "$st" = success ] && break; sleep 3
  done
  [ "$(api GET /branches/main | jq -r .commit.id)" = "$(api GET /branches/prod | jq -r .commit.id)" ] && return 0
  n=$(api GET "/pulls?state=open&limit=50" | jq -r '[.[] | select(.head.label == "main" and .base.ref == "prod")][0].number // empty')
  [ -n "$n" ] || n=$(pr promote | sed -n 's/^#\([0-9]*\).*/\1/p')
  pr merge "$n" fast-forward-only
}
m=$(api GET "/pulls?state=closed&limit=50" | jq -r '[.[] | select(.head.label == "alex/r1-export" and .merged)][0].merge_commit_sha')
git fetch -q origin; git switch -q -C revert-export origin/main
if git merge-base --is-ancestor "$m" HEAD && ! git log --format=%B origin/main | grep -q "This reverts commit $m"; then
  git revert --no-edit -m 1 "$m" && git reset -q --soft HEAD~1   # ship commits it again with its own message
  ship "Revert alex's export filter: p2 lost the route to p1's loopback"$'\n\n'"This reverts commit $m."
else git switch -q main; fi
promote
