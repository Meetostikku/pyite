#!/bin/bash
# ctl: your workstation. Git, Python, curl, jq and OpenSSH are in the image (pyite/auto); this script gives ctl its
# address on the ops LAN, your SSH key for the routers, sshd for the colleagues' bots, sam's account, your Git
# identity and Gitea login, the command log, the helpers `pr` and `rb-review`, and once Gitea is up a clone of
# netops/network in /root/network (and sam's in /home/sam/network) and the team's tools rb-lint and rb-follow.
ip addr add 192.168.0.10/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up   # the same MTU as sw1, or full-size packets are lost on the bridge
ip -6 route del default dev eth0 2>/dev/null

# SSH to the routers: `ssh edge2 'show bgp summary'` logs in as netops, whose login shell is FRR's vtysh.
# A test key pair for this lab series only: the routers have the public half.
mkdir -p /root/.ssh && chmod 700 /root/.ssh
cat > /root/.ssh/id_ed25519 <<'KEY'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACDhvPN/meN9utfrdbQsayEvYa2A4r8npCVLG2+Tv59nAgAAAKD80chd/NHI
XQAAAAtzc2gtZWQyNTUxOQAAACDhvPN/meN9utfrdbQsayEvYa2A4r8npCVLG2+Tv59nAg
AAAECV01ogL/z5jgwpShsKdllz0SxT34DKDX2dFLfR6WoMkOG883+Z43261+t1tCxrIS9h
rYDivyekJUsbb5O/n2cCAAAAFnlvdUBjdGwgKGxhYiB0ZXN0IGtleSkBAgMEBQYH
-----END OPENSSH PRIVATE KEY-----
KEY
chmod 600 /root/.ssh/id_ed25519
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOG883+Z43261+t1tCxrIS9hrYDivyekJUsbb5O/n2cC you@ctl (lab test key)' > /root/.ssh/id_ed25519.pub
cat > /root/.ssh/config <<'CONF'
Host edge1 edge2 core1 core2
  User netops
  StrictHostKeyChecking accept-new
  LogLevel ERROR
CONF

# sshd on the ops LAN address, for one caller: the colleagues' bots on git (pyite-bots, as root with git's root
# key) run rb-follow here. Key logins only. A test key pair for this lab series only: git holds the private half.
mkdir -p /etc/ssh/sshd_config.d
printf 'ListenAddress 192.168.0.10\nPasswordAuthentication no\nKbdInteractiveAuthentication no\nPermitRootLogin prohibit-password\n' > /etc/ssh/sshd_config.d/pyite.conf
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIAbHYcyCzroLxkvHt/L14xa1cHXVzdvJDrlntG6eUQzf root@git (lab test key)' > /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
systemctl start ssh.service

# sam: your colleague's account on ctl. rb-follow (tools/rb-follow.py in netops/network) runs a runbook's steps as
# him, in a fresh login shell, with his own key for the routers and his own clone in /home/sam/network: what a
# runbook only works with on your account (a file in your home, an alias) gets stuck there.
id sam >/dev/null 2>&1 || useradd -m -s /bin/bash sam
mkdir -p /home/sam/.ssh
cat > /home/sam/.ssh/id_ed25519 <<'KEY'
-----BEGIN OPENSSH PRIVATE KEY-----
b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
QyNTUxOQAAACDOC4jqQs5k78E6+v3Q+ZoXtkznIsignYqx5Z/mOmNO0wAAAKCmhzEepocx
HgAAAAtzc2gtZWQyNTUxOQAAACDOC4jqQs5k78E6+v3Q+ZoXtkznIsignYqx5Z/mOmNO0w
AAAEBr5KmrKIPRI4WXGBECRrX/HLbKukAIpRhDVF0cn1JtzM4LiOpCzmTvwTr6/dD5mhe2
TOciyKCdirHln+Y6Y07TAAAAFnNhbUBjdGwgKGxhYiB0ZXN0IGtleSkBAgMEBQYH
-----END OPENSSH PRIVATE KEY-----
KEY
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIM4LiOpCzmTvwTr6/dD5mhe2TOciyKCdirHln+Y6Y07T sam@ctl (lab test key)' > /home/sam/.ssh/id_ed25519.pub
cp /root/.ssh/config /home/sam/.ssh/config
chown -R sam:sam /home/sam/.ssh; chmod 700 /home/sam/.ssh; chmod 600 /home/sam/.ssh/id_ed25519
runuser -u sam -- git config --global user.name sam
runuser -u sam -- git config --global user.email sam@copperleaf.test
runuser -u sam -- git config --global credential.helper store
printf 'http://sam:sam-lab-pw1@git:3000\n' > /home/sam/.git-credentials
chown sam:sam /home/sam/.git-credentials; chmod 600 /home/sam/.git-credentials
# rb-review COMMIT: what sam's review bot runs (configs/bots.yaml): rb-lint on every runbook a pull request changes,
# at its head commit, in sam's clone. Exit 0 when they pass (or none changed).
cat > /usr/local/bin/rb-review <<'SH'
#!/bin/bash
# rb-review COMMIT: rb-lint on each runbook (runbooks/*.md but README.md) that COMMIT changes against main, as sam
set -u
c=${1:?usage: rb-review COMMIT}
# the bot's rule passes {{ event.pr.sha }}; unfilled (a pyite-bots without #1593), review the newest updated open PR
if [[ $c == *"{"* ]]; then
  r=$(curl -sS --max-time 20 --retry 3 -u sam:sam-lab-pw1 -w '\n%{http_code}' "http://git:3000/api/v1/repos/netops/network/pulls?state=open&sort=recentupdate&limit=1") || exit 2
  code=${r##*$'\n'}; r=${r%$'\n'*}
  [ "$code" -lt 400 ] 2>/dev/null || { echo "rb-review: GET pulls refused (HTTP $code): $r" >&2; exit 2; }
  c=$(jq -r '.[0].head.sha // empty' <<<"$r")
fi
[[ $c =~ ^[0-9a-f]{7,40}$ ]] || { echo "rb-review: $c is not a commit id"; exit 2; }
exec runuser -u sam -- bash -c '
  cd /home/sam/network || exit 2
  git fetch -q origin "+refs/heads/*:refs/remotes/origin/*" "+refs/pull/*/head:refs/remotes/origin/pr/*" || exit 2
  files=$(git diff --name-only --diff-filter=AM "origin/main...$0" -- "runbooks/*.md") || exit 2
  files=$(grep -v "^runbooks/README.md$" <<<"$files")
  [ -n "$files" ] || { echo "no runbook changed"; exit 0; }
  rc=0; d=$(mktemp -d)
  for f in $files; do mkdir -p "$d/$(dirname "$f")"; git show "$0:$f" > "$d/$f"; (cd "$d" && rb-lint "$f") || rc=1; done
  rm -rf "$d"; exit $rc' "$c"
SH
chmod 755 /usr/local/bin/rb-review

# The command log: every command you type in an interactive bash on ctl is appended to
# /var/log/pyite/commands.jsonl as {"t": <seconds since 1970>, "cmd": "...", "rc": <exit code>, "by": "you"}
# (the Runs view compares a run by hand with a run by the pipeline from it). Empty lines and a prompt redrawn
# without a new command are not logged.
mkdir -p /var/log/pyite && touch /var/log/pyite/commands.jsonl
cat > /etc/profile.d/pyite-cmdlog.sh <<'SH'
# pyite-cmdlog: log each command typed in an interactive bash to /var/log/pyite/commands.jsonl (lab series rb-run)
case $- in *i*) ;; *) return 0 2>/dev/null ;; esac
[ -n "${BASH_VERSION:-}" ] || return 0
[ -n "${__pyite_cmdlog_on:-}" ] && return 0
__pyite_cmdlog_on=1
HISTCONTROL=ignorespace      # keep repeated commands: each run counts
__pyite_cmdlog() {
  local rc=$? n c
  c=$(HISTTIMEFORMAT= builtin history 1)
  n=$(printf '%s' "$c" | awk '{print $1; exit}')
  c=$(printf '%s' "$c" | sed -E '1s/^ *[0-9]+\*? *//')
  if [ -z "${__pyite_cmdlog_last+x}" ]; then __pyite_cmdlog_last=$n; return $rc; fi   # the first prompt
  if [ -n "$c" ] && [ "$n" != "$__pyite_cmdlog_last" ]; then
    jq -cn --argjson t "$(date +%s.%3N)" --arg cmd "$c" --argjson rc "$rc" '{t: $t, cmd: $cmd, rc: $rc, by: "you"}' \
      >> /var/log/pyite/commands.jsonl 2>/dev/null
  fi
  __pyite_cmdlog_last=$n
  return $rc
}
PROMPT_COMMAND="__pyite_cmdlog${PROMPT_COMMAND:+; $PROMPT_COMMAND}"
SH
grep -q pyite-cmdlog /etc/bash.bashrc || printf '\n# the lab'"'"'s command log\n. /etc/profile.d/pyite-cmdlog.sh\n' >> /etc/bash.bashrc
# root's own .bashrc sets HISTCONTROL again after /etc/bash.bashrc: keep repeats there too
[ -f /root/.bashrc ] && sed -i 's/^HISTCONTROL=.*/HISTCONTROL=ignorespace/' /root/.bashrc

git config --global user.name you
git config --global user.email you@copperleaf.test
git config --global init.defaultBranch main
# Test credentials for this lab series only.
printf 'user: you\npassword: you-lab-pw1\n' > /root/gitea-login.txt
chmod 600 /root/gitea-login.txt

# pr: pull requests and pipeline runs of netops/network from the command line, through Gitea's API (read it:
# cat /usr/local/bin/pr)
cat > /usr/local/bin/pr <<'SH'
#!/bin/bash
# pr: pull requests and pipeline runs of netops/network, through Gitea's API (lab series rb-run)
#   pr open [TITLE]       push the current branch and open a pull request into main
#   pr list               the open pull requests
#   pr checks N           the checks (commit statuses) and reviews on pull request N
#   pr comment N TEXT     comment on pull request N (or on any issue N of netops/network)
#   pr comments N         the comments on pull request N
#   pr merge N            merge N, waiting up to 4 minutes for its approval
#   pr runs [COUNT]       the last pipeline runs, each with its jobs and their state
#   pr log JOB            the log of one job (its number from pr runs)
REPO=netops/network
API=http://git:3000/api/v1/repos/$REPO
T=$(cat ~/.config/gitea/token)
# a refused call (HTTP 400 or more) prints Gitea's reply on stderr, and the subcommand exits non-zero (pipefail)
set -o pipefail
raw() { m=$1; p=$2; shift 2; curl -sS --max-time 20 --retry 3 -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$API$p" "$@"; }
api() {
  local r code; r=$(raw "$@" -w '\n%{http_code}') || return 1
  code=${r##*$'\n'}; r=${r%$'\n'*}
  [ "$code" -lt 400 ] 2>/dev/null || { echo "pr: $1 $2 refused (HTTP $code): $r" >&2; return 1; }
  printf '%s' "$r"
}
show() { jq -r '"#\(.number) \(.title) (\(.head.label) -> \(.base.ref)) \(.html_url // "")"'; }
case $1 in
  open)
    b=$(git rev-parse --abbrev-ref HEAD)
    git push -q -u origin "$b" || exit 1
    title=${2:-$(git log -1 --format=%s)}
    api POST /pulls -d "$(jq -n --arg t "$title" --arg h "$b" '{title: $t, head: $h, base: "main"}')" | show ;;
  list)
    api GET "/pulls?state=open" | jq -r '.[] | "#\(.number) \(.user.login): \(.title) (\(.head.label) -> \(.base.ref))"' ;;
  checks)
    sha=$(api GET "/pulls/$2" | jq -r .head.sha) || exit 1
    echo "pull request #$2, head ${sha:0:10}:"
    api GET "/commits/$sha/statuses?limit=50" | jq -r 'sort_by(-.id) | unique_by(.context) | .[] | "  check  \(.context): \(.status) (\(.description))"' || exit 1
    api GET "/pulls/$2/reviews" | jq -r '.[] | "  review \(.user.login): \(.state) on \(.commit_id[0:10])"' ;;
  comment)
    n=$2; shift 2
    api POST "/issues/$n/comments" -d "$(jq -n --arg b "$*" '{body: $b}')" | jq -r '"comment \(.id) on #'"$n"'"' ;;
  comments)
    api GET "/issues/$2/comments" | jq -r '.[] | "--- \(.user.login), \(.created_at):\n\(.body)\n"' ;;
  merge)
    for i in $(seq 48); do
      out=$(raw POST "/pulls/$2/merge" -d '{"Do": "merge"}' -w '\n%{http_code}')
      code=$(tail -n1 <<<"$out")
      case $code in
        200) echo "merged #$2"; exit 0 ;;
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
      api GET "/actions/runs/$id/jobs" | jq -r '.jobs[] | "    job \(.id) \(.name): \(.status) \(.conclusion // "")"' || exit 1
    done ;;
  log)
    api GET "/actions/jobs/$2/logs" | sed -E 's/^[0-9T:.-]+Z //' ;;
  *)
    sed -n '3,11p' "$0"; exit 1 ;;
esac
SH
chmod 755 /usr/local/bin/pr

# Once Gitea is up: a token for ctl in Git's credential store, then the clone.
(
  # wait_for N S WHAT COND: try COND (a shell condition) up to N times, S seconds apart; then say so on stderr, return 1
  wait_for() { for i in $(seq "$1"); do eval "$4" && return 0; sleep "$2"; done; echo "ctl setup: timed out after ~$(($1 * $2))s waiting for $3" >&2; return 1; }
  wait_for 240 1 "Gitea (http://git:3000/api/healthz)" 'curl -sf --max-time 5 http://git:3000/api/healthz >/dev/null' || exit 1
  mkdir -p /root/.config/gitea && chmod 700 /root/.config/gitea
  token() {
    curl -sS --max-time 20 --retry 3 -u you:you-lab-pw1 -H "Content-Type: application/json" -X POST http://git:3000/api/v1/users/you/tokens \
      -d '{"name": "ctl", "scopes": ["write:repository", "write:issue", "read:user", "read:organization"]}' \
      | jq -r '.sha1 // empty' > /root/.config/gitea/token
    [ -s /root/.config/gitea/token ]
  }
  wait_for 60 2 "a Gitea token for you (POST /users/you/tokens)" token || exit 1
  chmod 600 /root/.config/gitea/token
  git config --global credential.helper store
  printf 'http://you:%s@git:3000\n' "$(cat /root/.config/gitea/token)" > /root/.git-credentials
  chmod 600 /root/.git-credentials
  # until git.sh has pushed the team's history
  wait_for 90 2 "main of netops/network (git.sh pushes the team's history)" '[ -n "$(git ls-remote http://git:3000/netops/network.git refs/heads/main 2>/dev/null)" ]' || exit 1
  git clone -q http://git:3000/netops/network.git /root/network
  runuser -u sam -- git clone -q http://git:3000/netops/network.git /home/sam/network
  # the team's tools on your PATH: rb-lint (the runbook layout check) and rb-follow (follows a runbook literally)
  install -m 755 /root/network/tools/rb-lint.py /usr/local/bin/rb-lint
  install -m 755 /root/network/tools/rb-follow.py /usr/local/bin/rb-follow
) >/var/log/ctl-setup.log 2>&1 &
