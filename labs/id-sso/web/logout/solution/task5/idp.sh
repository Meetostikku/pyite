# api1's client gets a secret it knows, to authenticate at Keycloak's introspection endpoint
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
aid=$(kcadm.sh get clients -r harbor -q clientId=api1 --fields id --format csv --noquotes)
kcadm.sh update "clients/$aid" -r harbor -s secret=api1-Lab-Secret-2026
