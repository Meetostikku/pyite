# Task 3: rewrite a fresh clone with git filter-repo so the old value reads REMOVED, force-push every branch with
# main's rule opened for sam alone, lock main again, and make the clean clone ctl's /root/routers
cd /root
rm -rf /root/routers-clean
git clone -q http://git:3000/netops/routers.git routers-clean
cd /root/routers-clean
printf 'Rk7-bgp-2025==>REMOVED\n' > /root/replace.txt
git filter-repo --replace-text /root/replace.txt
git remote add origin http://git:3000/netops/routers.git
T=$(cat /root/.config/gitea/token); P="http://git:3000/api/v1/repos/netops/routers/branch_protections/main"
curl -sS -o /dev/null -H "Authorization: token $T" -H "Content-Type: application/json" -X PATCH "$P" \
  -d '{"enable_push": true, "enable_push_whitelist": true, "push_whitelist_usernames": ["sam"],
       "enable_force_push": true, "enable_force_push_allowlist": true, "force_push_allowlist_usernames": ["sam"]}'
git push -q --force --branches origin
curl -sS -o /dev/null -H "Authorization: token $T" -H "Content-Type: application/json" -X PATCH "$P" \
  -d '{"enable_push": false, "enable_push_whitelist": false, "push_whitelist_usernames": [],
       "enable_force_push": false, "enable_force_push_allowlist": false, "force_push_allowlist_usernames": []}'
git fetch -q origin && git branch -q -u origin/main main
cd /root && rm -rf /root/routers && mv /root/routers-clean /root/routers
cd /root/routers && pre-commit install >/dev/null
true
