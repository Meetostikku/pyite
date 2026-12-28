# Keycloak: sign alice out of every session, and revoke the offline token her mail app keeps
# (dc1's step of this task waited for Keycloak to start; a step on idp has 2 minutes, so this one waits 60 s at most)
end=$((SECONDS + 60))
until [ -e /tmp/idp-ready ] || [ $SECONDS -ge $end ]; do sleep 1; done
while :; do
  id=$(timeout 20 kcadm.sh get users -r harbor -q username=alice -q exact=true --fields id --format csv --noquotes 2>/dev/null | grep -E '^[0-9a-f-]{36}$' | head -1)
  c=$(timeout 20 kcadm.sh get clients -r harbor -q clientId=mailapp --fields id --format csv --noquotes 2>/dev/null | grep -E '^[0-9a-f-]{36}$' | head -1)
  [ -n "$id" ] && [ -n "$c" ] && break
  [ $SECONDS -ge $end ] && { echo "Keycloak has no user alice or client mailapp in realm harbor yet"; exit 1; }
  sleep 2
done
kcadm.sh create users/$id/logout -r harbor
kcadm.sh delete users/$id/consents/mailapp -r harbor 2>/dev/null; true
kcadm.sh get users/$id/offline-sessions/$c -r harbor
