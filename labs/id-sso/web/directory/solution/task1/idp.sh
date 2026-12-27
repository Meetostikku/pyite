# the office directory as a read-only user store: LDAPS to ldap1, bound as the read-only account keycloak
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
rid=$(kcadm.sh get realms/harbor --fields id --format csv --noquotes)
kcadm.sh get components -r harbor -q name=office-directory --fields id --format csv --noquotes | grep -q . || \
  kcadm.sh create components -r harbor -s name=office-directory -s providerId=ldap \
    -s providerType=org.keycloak.storage.UserStorageProvider -s parentId="$rid" \
    -s 'config.enabled=["true"]' -s 'config.vendor=["other"]' -s 'config.editMode=["READ_ONLY"]' \
    -s 'config.connectionUrl=["ldaps://ldap1"]' -s 'config.useTruststoreSpi=["always"]' \
    -s 'config.authType=["simple"]' -s 'config.bindDn=["cn=keycloak,ou=services,dc=harbor,dc=test"]' \
    -s 'config.bindCredential=["Keycloak-2026"]' -s 'config.usersDn=["ou=people,dc=harbor,dc=test"]' \
    -s 'config.searchScope=["1"]' -s 'config.userObjectClasses=["inetOrgPerson"]' \
    -s 'config.usernameLDAPAttribute=["uid"]' -s 'config.rdnLDAPAttribute=["uid"]' \
    -s 'config.uuidLDAPAttribute=["entryUUID"]' -s 'config.importEnabled=["true"]' \
    -s 'config.syncRegistrations=["false"]' -s 'config.trustEmail=["true"]' -s 'config.cachePolicy=["NO_CACHE"]'
# Keycloak's default "first name" mapper reads cn (the full name); the directory keeps the first name in givenName
lid=$(kcadm.sh get components -r harbor -q name=office-directory --fields id --format csv --noquotes)
fid=$(kcadm.sh get components -r harbor -q parent="$lid" -q name="first name" --fields id --format csv --noquotes)
[ -n "$fid" ] && kcadm.sh update "components/$fid" -r harbor -s 'config."ldap.attribute"=["givenName"]'
