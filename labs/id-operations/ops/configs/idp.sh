# idp: Keycloak 26.8.4 (pyite/keycloak), the office's identity provider, realm harbor. Here the people come from
# the domain: Keycloak reads dc1 read-only over LDAPS (user federation, vendor Active Directory), bound as the
# service account svc-keycloak, and brings the domain's groups in. app1 is its one app (OpenID Connect).
# The node's command (pyite-keycloak-start) starts Keycloak trusting dc1's CA (PYITE_TRUST_URL).
ip link set eth1 mtu 1500
ip addr add 10.60.0.10/24 dev eth1
# lab plumbing: names from the DC's zone ad.harbor.test (series names: off)
printf 'nameserver 10.60.0.11\nsearch ad.harbor.test\n' > /etc/resolv.conf
# the office's setup, run once Keycloak answers (below)
cat > /tmp/office.sh <<'OFFICE'
# the base realm's own test users step aside (once, before the domain is connected): the domain is where the
# office's people live now
if ! kcadm.sh get components -r harbor -q name=domain --fields id --format csv --noquotes | grep -q .; then
  for u in alice bob carol dave; do
    id=$(kcadm.sh get users -r harbor -q username=$u -q exact=true --fields id --format csv --noquotes)
    [ -n "$id" ] && kcadm.sh delete "users/$id" -r harbor
  done
fi
# wait for dc1's LDAPS (the domain is built at lab start)
for i in $(seq 180); do (exec 3<>/dev/tcp/dc1.ad.harbor.test/636) 2>/dev/null && break; sleep 2; done
rid=$(kcadm.sh get realms/harbor --fields id --format csv --noquotes)
kcadm.sh get components -r harbor -q name=domain --fields id --format csv --noquotes | grep -q . || \
  kcadm.sh create components -r harbor -s name=domain -s providerId=ldap \
    -s providerType=org.keycloak.storage.UserStorageProvider -s parentId="$rid" \
    -s 'config.enabled=["true"]' -s 'config.vendor=["ad"]' -s 'config.editMode=["READ_ONLY"]' \
    -s 'config.connectionUrl=["ldaps://dc1.ad.harbor.test"]' -s 'config.useTruststoreSpi=["always"]' \
    -s 'config.authType=["simple"]' -s 'config.bindDn=["CN=svc-keycloak,OU=Services,DC=ad,DC=harbor,DC=test"]' \
    -s 'config.bindCredential=["Svc-Keycloak-2026"]' -s 'config.usersDn=["OU=Staff,DC=ad,DC=harbor,DC=test"]' \
    -s 'config.searchScope=["2"]' -s 'config.userObjectClasses=["person, organizationalPerson, user"]' \
    -s 'config.usernameLDAPAttribute=["sAMAccountName"]' -s 'config.rdnLDAPAttribute=["cn"]' \
    -s 'config.uuidLDAPAttribute=["objectGUID"]' -s 'config.importEnabled=["true"]' \
    -s 'config.syncRegistrations=["false"]' -s 'config.trustEmail=["true"]' -s 'config.cachePolicy=["NO_CACHE"]'
lid=$(kcadm.sh get components -r harbor -q name=domain --fields id --format csv --noquotes)
# the domain's groups (objectClass group, member = a person's DN) onto the realm's groups of the same names
kcadm.sh get components -r harbor -q parent="$lid" -q name=domain-groups --fields id --format csv --noquotes | grep -q . || \
  kcadm.sh create components -r harbor -s name=domain-groups -s providerId=group-ldap-mapper \
    -s providerType=org.keycloak.storage.ldap.mappers.LDAPStorageMapper -s parentId="$lid" \
    -s 'config."groups.dn"=["OU=Staff,DC=ad,DC=harbor,DC=test"]' -s 'config."group.name.ldap.attribute"=["cn"]' \
    -s 'config."group.object.classes"=["group"]' -s 'config."membership.ldap.attribute"=["member"]' \
    -s 'config."membership.attribute.type"=["DN"]' -s 'config."membership.user.ldap.attribute"=["sAMAccountName"]' \
    -s 'config.mode=["READ_ONLY"]' -s 'config."user.roles.retrieve.strategy"=["LOAD_GROUPS_BY_MEMBER_ATTRIBUTE"]' \
    -s 'config."preserve.group.inheritance"=["false"]' -s 'config."ignore.missing.groups"=["false"]' \
    -s 'config."drop.non.existing.groups.during.sync"=["false"]' -s 'config."groups.path"=["/"]'
# the domain's groups into the realm now (groups the realm doesn't have yet, such as netadmins, are created)
mid=$(kcadm.sh get components -r harbor -q parent="$lid" -q name=domain-groups --fields id --format csv --noquotes)
kcadm.sh create "user-storage/$lid/mappers/$mid/sync?direction=fedToKeycloak" -r harbor >/dev/null 2>&1 || true
# app1's page origin in the browser (PYITE_WEB_ORIGIN_APP1_80, from the .clab.yml)
A=${PYITE_WEB_ORIGIN_APP1_80:-http://iam-ops--app1--80.localhost:8081}
# app1: a confidential OpenID Connect client, code flow with PKCE, one exact redirect URI, the groups scope
id=$(kcadm.sh get clients -r harbor -q clientId=app1 --fields id --format csv --noquotes)
[ -n "$id" ] || id=$(kcadm.sh create clients -r harbor -i -s clientId=app1 -s name="app1 (intranet)" -s protocol=openid-connect \
  -s publicClient=false -s secret=app1-Lab-Secret-2026 -s standardFlowEnabled=true -s implicitFlowEnabled=false \
  -s directAccessGrantsEnabled=false -s serviceAccountsEnabled=false -s 'redirectUris=["'"$A"'/redirect_uri"]' \
  -s 'webOrigins=["'"$A"'"]' -s 'attributes."pkce.code.challenge.method"=S256')
gid=$(kcadm.sh get client-scopes -r harbor --fields id,name --format csv --noquotes | grep ',groups$' | cut -d, -f1)
kcadm.sh update "clients/$id/default-client-scopes/$gid" -r harbor
# mailapp: the office's mail client on the staff workstations, a public client that signs in with the person's
# password and keeps an offline token (scope offline_access), so mail syncs without a new sign-in
kcadm.sh get clients -r harbor -q clientId=mailapp --fields id --format csv --noquotes | grep -q . || \
  kcadm.sh create clients -r harbor -s clientId=mailapp -s name="mail client" -s protocol=openid-connect \
    -s publicClient=true -s standardFlowEnabled=false -s directAccessGrantsEnabled=true
OFFICE
# lab plumbing: kcadm.sh (Keycloak's admin command line) signed in as the master realm's administrator,
# admin / Admin-Lab-2026 (lab-only), then the office's setup: the domain as the user store, and app1
setsid bash -c '
for i in $(seq 600); do
  (exec 3<>/dev/tcp/127.0.0.1/8080 && printf "GET /realms/harbor HTTP/1.0\r\n\r\n" >&3 && cat <&3) 2>/dev/null | grep -q "\"realm\"" && break
  sleep 1
done
for i in $(seq 60); do
  kcadm.sh config credentials --server http://127.0.0.1:8080 --realm master --user admin --password Admin-Lab-2026 >/tmp/kcadm-login.log 2>&1 && break
  sleep 3
done
bash /tmp/office.sh >/tmp/office-setup.log 2>&1
touch /tmp/idp-ready' >/dev/null 2>&1 < /dev/null &
true
