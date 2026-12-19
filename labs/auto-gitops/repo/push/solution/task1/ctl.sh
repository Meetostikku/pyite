# Task 1: a token for ctl, kept in Git's credential store; origin is Gitea; main pushed
mkdir -p /root/.config/gitea && chmod 700 /root/.config/gitea
if [ ! -s /root/.config/gitea/token ]; then
  curl -sS -u sam:sam-lab-pw1 -H "Content-Type: application/json" -X POST http://git:3000/api/v1/users/sam/tokens \
    -d '{"name": "ctl", "scopes": ["write:repository", "write:issue", "read:user"]}' | jq -r .sha1 > /root/.config/gitea/token
  chmod 600 /root/.config/gitea/token
fi
git config --global credential.helper store
printf 'http://sam:%s@git:3000\n' "$(cat /root/.config/gitea/token)" > /root/.git-credentials
chmod 600 /root/.git-credentials
cd /root/routers
git remote add origin http://git:3000/netops/routers.git 2>/dev/null || git remote set-url origin http://git:3000/netops/routers.git
git push -u origin main
