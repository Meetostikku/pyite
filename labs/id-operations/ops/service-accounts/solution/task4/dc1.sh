# rollover, step 1: a second account for Keycloak, with a new password, in the same groups (the old one keeps working)
samba-tool user show svc-keycloak2 >/dev/null 2>&1 || samba-tool user create svc-keycloak2 'Svc-Keycloak-2026-b' --userou=OU=Services --description="service account (Keycloak, from Dec 2026)"
samba-tool user setexpiry svc-keycloak2 --noexpiry >/dev/null
samba-tool group show service-accounts >/dev/null 2>&1 && { samba-tool group listmembers service-accounts | grep -qx svc-keycloak2 || samba-tool group addmembers service-accounts svc-keycloak2; }
true

# Keycloak takes a while to start: wait here (at most 5 min, a host node has the time) until its realm
# harbor answers, before the step on idp, which runs after this one and has only 120 s
end=$((SECONDS + 300))
until curl -sf -o /dev/null -m 5 http://10.60.0.10:8080/realms/harbor || [ $SECONDS -ge $end ]; do sleep 2; done
true
