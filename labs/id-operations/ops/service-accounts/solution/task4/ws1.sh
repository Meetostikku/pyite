# step 3 of the rollover, once a sign-in works through the new account: the old account is disabled
for i in $(seq 20); do pyite-sso-walk --user bob --password Bob-2026 ${PYITE_WEB_ORIGIN_APP1_80:-http://iam-ops--app1--80.localhost:8081}/whoami 2>&1 | tail -1 | grep -q "user: bob" && break; sleep 3; done
samba-tool user disable svc-keycloak -H ldap://dc1.ad.harbor.test -U administrator%Harbor-Admin-2026 2>/dev/null
