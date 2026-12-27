# api1 as a client of its own (it signs nobody in), and an audience mapper on app1: app1's access tokens name api1
# Keycloak takes a few seconds after the lab starts: wait until it answers and kcadm.sh is signed in (configs/idp.sh)
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
kcadm.sh get clients -r harbor -q clientId=api1 --fields id --format csv --noquotes 2>/dev/null | grep -q . || \
  kcadm.sh create clients -r harbor -s clientId=api1 -s name="api1 (orders API)" -s protocol=openid-connect \
    -s publicClient=false -s standardFlowEnabled=false -s implicitFlowEnabled=false \
    -s directAccessGrantsEnabled=false -s serviceAccountsEnabled=false
aid=$(kcadm.sh get clients -r harbor -q clientId=app1 --fields id --format csv --noquotes)
kcadm.sh get "clients/$aid/protocol-mappers/models" -r harbor --fields name 2>/dev/null | grep -q '"api1 audience"' || \
  kcadm.sh create "clients/$aid/protocol-mappers/models" -r harbor -s name="api1 audience" -s protocol=openid-connect \
    -s protocolMapper=oidc-audience-mapper -s 'config."included.client.audience"=api1' \
    -s 'config."access.token.claim"=true' -s 'config."id.token.claim"=false'
