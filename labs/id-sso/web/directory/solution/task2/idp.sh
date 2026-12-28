# the directory's groups, read from ou=groups (groupOfNames, member = a person's DN), into Keycloak's groups
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
lid=$(kcadm.sh get components -r harbor -q name=office-directory --fields id --format csv --noquotes)
kcadm.sh get components -r harbor -q parent="$lid" -q name=directory-groups --fields id --format csv --noquotes | grep -q . || \
  kcadm.sh create components -r harbor -s name=directory-groups -s providerId=group-ldap-mapper \
    -s providerType=org.keycloak.storage.ldap.mappers.LDAPStorageMapper -s parentId="$lid" \
    -s 'config."groups.dn"=["ou=groups,dc=harbor,dc=test"]' -s 'config."group.name.ldap.attribute"=["cn"]' \
    -s 'config."group.object.classes"=["groupOfNames"]' -s 'config."membership.ldap.attribute"=["member"]' \
    -s 'config."membership.attribute.type"=["DN"]' -s 'config."membership.user.ldap.attribute"=["uid"]' \
    -s 'config.mode=["READ_ONLY"]' -s 'config."user.roles.retrieve.strategy"=["LOAD_GROUPS_BY_MEMBER_ATTRIBUTE"]' \
    -s 'config."preserve.group.inheritance"=["false"]' -s 'config."ignore.missing.groups"=["false"]' \
    -s 'config."drop.non.existing.groups.during.sync"=["false"]' -s 'config."groups.path"=["/"]'
mid=$(kcadm.sh get components -r harbor -q parent="$lid" -q name=directory-groups --fields id --format csv --noquotes)
kcadm.sh create "user-storage/$lid/mappers/$mid/sync?direction=fedToKeycloak" -r harbor >/dev/null 2>&1 || true
