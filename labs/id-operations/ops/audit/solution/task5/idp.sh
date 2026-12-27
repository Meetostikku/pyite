# admin events: every change made through the admin console or kcadm.sh, with what changed (details)
# (dc1's step of this task waited for Keycloak to start; a step on idp has 2 minutes, so this one waits 60 s at most)
end=$((SECONDS + 60))
until [ -e /tmp/idp-ready ] || [ $SECONDS -ge $end ]; do sleep 1; done
until timeout 30 kcadm.sh update realms/harbor -s adminEventsEnabled=true -s adminEventsDetailsEnabled=true 2>/dev/null; do
  [ $SECONDS -ge $end ] && { echo "Keycloak does not answer yet"; exit 1; }
  sleep 2
done
kcadm.sh get realms/harbor --fields eventsListeners,adminEventsEnabled,adminEventsDetailsEnabled
