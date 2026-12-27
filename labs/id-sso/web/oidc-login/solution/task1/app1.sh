# Keycloak takes a while to start: wait (at most 5 min) until it answers on the LAN, before the steps on idp,
# which run after this one
end=$((SECONDS + 300))
until curl -sf -o /dev/null -m 5 http://idp:8080/realms/harbor || [ $SECONDS -ge $end ]; do sleep 2; done
