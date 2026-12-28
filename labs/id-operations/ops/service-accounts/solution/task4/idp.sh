# rollover, step 2: Keycloak binds as the new account (a sign-in then proves it), step 3: the old account goes
# (dc1's step of this task waited for Keycloak to start; a step on idp has 2 minutes, so this one waits 60 s at most)
# the domain's connection id: a UUID, or 22 characters of base64url (Keycloak 26 gives some components a short id)
end=$((SECONDS + 60))
until [ -e /tmp/idp-ready ] || [ $SECONDS -ge $end ]; do sleep 1; done
while :; do
  lid=$(timeout 20 kcadm.sh get components -r harbor -q name=domain --fields id --format csv --noquotes 2>/dev/null | grep -E '^([0-9a-f-]{36}|[A-Za-z0-9_-]{22})$' | head -1)
  [ -n "$lid" ] && break
  [ $SECONDS -ge $end ] && { echo "no LDAP connection named domain in realm harbor yet"; exit 1; }
  sleep 2
done
kcadm.sh update "components/$lid" -r harbor -s 'config.bindDn=["CN=svc-keycloak2,OU=Services,DC=ad,DC=harbor,DC=test"]' -s 'config.bindCredential=["Svc-Keycloak-2026-b"]'
kcadm.sh create testLDAPConnection -r harbor -s action=testAuthentication -s connectionUrl=ldaps://dc1.ad.harbor.test \
  -s bindDn=CN=svc-keycloak2,OU=Services,DC=ad,DC=harbor,DC=test -s bindCredential=Svc-Keycloak-2026-b -s useTruststoreSpi=always 2>&1 | tail -2
