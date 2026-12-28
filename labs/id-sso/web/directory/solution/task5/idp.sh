# Keycloak looks for changed directory entries every 60 seconds (the LDAP component's changed-users sync)
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
lid=$(kcadm.sh get components -r harbor -q name=office-directory --fields id --format csv --noquotes)
kcadm.sh update "components/$lid" -r harbor -s 'config.changedSyncPeriod=["60"]'
