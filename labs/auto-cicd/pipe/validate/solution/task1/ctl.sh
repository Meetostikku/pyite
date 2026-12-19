# Task 1: the staging deploy token as a secret of the repository
R=/root/routers; for i in $(seq 180); do [ -d $R/.git ] && break; sleep 1; done; cd $R
T=$(cat ~/.config/gitea/token); U=http://git:3000/api/v1/repos/netops/routers
api() { m=$1; p=$2; shift 2; curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X "$m" "$U$p" "$@"; }
api PUT /actions/secrets/STAGING_DEPLOY_TOKEN -d "$(jq -n --arg v "$(sed -n 's/^staging: //p' /root/deploy-tokens.txt)" '{data: $v}')" >/dev/null
