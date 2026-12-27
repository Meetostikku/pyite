# Keycloak keeps the realm's sign-in events and admin changes, for a week
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
kcadm.sh update events/config -r harbor -s eventsEnabled=true -s eventsExpiration=604800 \
  -s adminEventsEnabled=true -s adminEventsDetailsEnabled=true
