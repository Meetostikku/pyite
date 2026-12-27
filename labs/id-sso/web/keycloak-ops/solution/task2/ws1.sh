# five wrong passwords for bob, then his right one (refused: locked), then the help desk clears his lockout
for i in 1 2 3 4 5; do
  pyite-sso-walk --user bob --password "Wrong-$i" http://sso-web--app1--80.localhost:8081/whoami </dev/null >/dev/null 2>&1
done
pyite-sso-walk --user bob --password Bob-2026 --totp-file /root/bob.totp http://sso-web--app1--80.localhost:8081/whoami </dev/null >/dev/null 2>&1
t=$(curl -s -d grant_type=password -d client_id=admin-cli -d username=admin -d password=Admin-Lab-2026 http://idp:8080/realms/master/protocol/openid-connect/token | jq -r .access_token)
uid=$(curl -s -H "Authorization: Bearer $t" "http://idp:8080/admin/realms/harbor/users?username=bob&exact=true" | jq -r ".[0].id")
curl -s -o /dev/null -X DELETE -H "Authorization: Bearer $t" "http://idp:8080/admin/realms/harbor/attack-detection/brute-force/users/$uid"
true
