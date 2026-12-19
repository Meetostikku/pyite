#!/bin/bash
# ctl: your workstation. Git, Python, curl and jq are in the image (pyite/auto); this script gives ctl its address on
# the management LAN, your Git identity and Gitea login, the deploy tokens you look after, the helper `pr`, and a
# clone of netops/routers in /root/routers once Gitea is up.
ip addr add 192.168.0.10/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up   # the same MTU as sw1, or full-size packets are lost on the bridge
ip -6 route del default dev eth0 2>/dev/null

git config --global user.name sam
git config --global user.email sam@netops.test
git config --global init.defaultBranch main
# Test credentials for this lab series only.
printf 'user: sam\npassword: sam-lab-pw1\n' > /root/gitea-login.txt
cat > /root/deploy-tokens.txt <<'EOF'
# The routers' deploy tokens (netapply, port 8080). One per environment: a staging token can't change prod.
# They belong in the pipeline's secrets, never in the repository.
staging: stg-lab-6f1c2e9a
prod: prd-lab-0b7d4a33
EOF
chmod 600 /root/gitea-login.txt /root/deploy-tokens.txt

# pr: pull requests and pipeline runs of netops/routers from the command line, through Gitea's API (read it:
# cat /usr/local/bin/pr). gitops-repo-push and gitops-repo-review taught the same calls with curl.
cat > /usr/local/bin/pr <<'SH'
#!/bin/bash
# pr: pull requests and pipeline runs of netops/routers, through Gitea's API (lab cicd-troubleshooting)
#   pr open [TITLE]       push the current branch and open a pull request into main
#   pr promote            open a pull request from main into prod
#   pr list               the open pull requests
#   pr checks N           the checks (commit statuses) and reviews on pull request N
#   pr merge N [STYLE]    merge N, waiting up to 4 minutes for its approval and checks. STYLE: merge (a merge
#                         commit, the default), squash, or fast-forward-only (the branch simply moves forward)
#   pr runs [COUNT]       the last pipeline runs, each with its jobs and their state
#   pr log JOB            the log of one job (its number from pr runs)
REPO=netops/routers
API=http://git:3000/api/v1/repos/$REPO
T=$(cat ~/.config/gitea/token)
api() { m=$1; p=$2; shift 2; curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$API$p" "$@"; }
show() { jq -r '"#\(.number) \(.title) (\(.head.label) -> \(.base.ref)) \(.html_url // "")"'; }
case $1 in
  open)
    b=$(git rev-parse --abbrev-ref HEAD)
    git push -q -u origin "$b" || exit 1
    title=${2:-$(git log -1 --format=%s)}
    api POST /pulls -d "$(jq -n --arg t "$title" --arg h "$b" '{title: $t, head: $h, base: "main"}')" | show ;;
  promote)
    api POST /pulls -d '{"title": "Promote main to prod", "head": "main", "base": "prod",
      "body": "Everything on main that prod does not have yet."}' | show ;;
  list)
    api GET "/pulls?state=open" | jq -r '.[] | "#\(.number) \(.user.login): \(.title) (\(.head.label) -> \(.base.ref))"' ;;
  checks)
    sha=$(api GET "/pulls/$2" | jq -r .head.sha)
    echo "pull request #$2, head ${sha:0:10}:"
    api GET "/commits/$sha/statuses?limit=50" | jq -r 'sort_by(-.id) | unique_by(.context) | .[] | "  check  \(.context): \(.status) (\(.description))"'
    api GET "/pulls/$2/reviews" | jq -r '.[] | "  review \(.user.login): \(.state) on \(.commit_id[0:10])"' ;;
  merge)
    style=${3:-merge}
    for i in $(seq 48); do
      out=$(api POST "/pulls/$2/merge" -d "{\"Do\": \"$style\"}" -w '\n%{http_code}')
      code=$(tail -n1 <<<"$out")
      case $code in
        200) echo "merged #$2 ($style)"; exit 0 ;;
        *) msg=$(head -n -1 <<<"$out" | jq -r '.message // empty' 2>/dev/null)
           [ "$msg" != "$last" ] && echo "not yet: ${msg:-HTTP $code}" && last=$msg ;;
      esac
      sleep 5
    done
    echo "gave up after 4 minutes: pr checks $2 shows what is missing"; exit 1 ;;
  runs)
    api GET "/actions/runs?limit=${2:-5}" | jq -r '.workflow_runs[] | "\(.id)\t\(.status) \(.conclusion // "")\t\(.event) \(.head_branch // "")\t\(.head_sha[0:10]) \(.display_title)"' |
    while IFS=$'\t' read -r id state where what; do
      echo "run $id: $where, $what: $state"
      api GET "/actions/runs/$id/jobs" | jq -r '.jobs[] | "    job \(.id) \(.name): \(.status) \(.conclusion // "")"'
    done ;;
  log)
    api GET "/actions/jobs/$2/logs" | sed -E 's/^[0-9T:.-]+Z //' ;;
  *)
    sed -n '3,11p' "$0"; exit 1 ;;
esac
SH
chmod 755 /usr/local/bin/pr

# Once Gitea is up: a token for ctl in Git's credential store (as in gitops-repo-push), then the clone.
(
  for i in $(seq 240); do curl -sf http://git:3000/api/healthz >/dev/null && break; sleep 1; done
  mkdir -p /root/.config/gitea && chmod 700 /root/.config/gitea
  for i in $(seq 60); do
    curl -sS -u sam:sam-lab-pw1 -H "Content-Type: application/json" -X POST http://git:3000/api/v1/users/sam/tokens \
      -d '{"name": "ctl", "scopes": ["write:repository", "write:issue", "read:user", "read:organization"]}' \
      | jq -r '.sha1 // empty' > /root/.config/gitea/token
    [ -s /root/.config/gitea/token ] && break; sleep 2
  done
  chmod 600 /root/.config/gitea/token
  git config --global credential.helper store
  printf 'http://sam:%s@git:3000\n' "$(cat /root/.config/gitea/token)" > /root/.git-credentials
  chmod 600 /root/.git-credentials
  for i in $(seq 90); do   # until git.sh has pushed the team's history
    [ -n "$(git ls-remote http://git:3000/netops/routers.git refs/heads/main 2>/dev/null)" ] && break; sleep 2
  done
  git clone -q http://git:3000/netops/routers.git /root/routers
) >/var/log/ctl-setup.log 2>&1 &
