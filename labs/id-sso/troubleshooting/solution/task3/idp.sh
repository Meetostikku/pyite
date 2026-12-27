# app1's access tokens name api1 in their audience
# the office's apps are set up in the background after Keycloak starts (configs/idp.sh): wait for that
for i in $(seq 90); do [ -e /tmp/apps-ready ] && break; sleep 1; done
for try in $(seq 4); do
  aid=$(kcadm.sh get clients -r harbor -q clientId=app1 --fields id --format csv --noquotes 2>/dev/null | grep -E '^[0-9a-f-]{36}$')
  [ -n "$aid" ] && break; sleep 2
done
[ -n "$aid" ] || { echo "no client app1 in realm harbor"; exit 1; }
kcadm.sh get "clients/$aid/protocol-mappers/models" -r harbor --fields name 2>/dev/null | grep -q '"api1 audience"' || \
  kcadm.sh create "clients/$aid/protocol-mappers/models" -r harbor -s name="api1 audience" -s protocol=openid-connect \
    -s protocolMapper=oidc-audience-mapper -s 'config."included.client.audience"=api1' \
    -s 'config."access.token.claim"=true' -s 'config."id.token.claim"=false'
