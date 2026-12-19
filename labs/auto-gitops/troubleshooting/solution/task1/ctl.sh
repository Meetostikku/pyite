# Task 1: Git's stored login gets a token that may push (the one in ~/.git-credentials may only read)
T=$(curl -sS -u sam:sam-lab-pw1 -H "Content-Type: application/json" -X POST http://git:3000/api/v1/users/sam/tokens \
  -d "{\"name\": \"ctl-git-$(date +%s)\", \"scopes\": [\"write:repository\", \"read:user\"]}" | jq -r .sha1)
printf 'http://sam:%s@git:3000\n' "$T" > /root/.git-credentials
chmod 600 /root/.git-credentials
