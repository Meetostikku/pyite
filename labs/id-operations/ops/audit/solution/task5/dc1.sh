# Keycloak takes a while to start: wait here (at most 5 min, a host node has the time) until its realm
# harbor answers, before the step on idp, which runs after this one and has only 120 s
end=$((SECONDS + 300))
until curl -sf -o /dev/null -m 5 http://10.60.0.10:8080/realms/harbor || [ $SECONDS -ge $end ]; do sleep 2; done
true
