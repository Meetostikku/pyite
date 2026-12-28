# app1 as a confidential OpenID Connect client: code flow only, one exact redirect URI, PKCE S256, the groups scope
# Keycloak takes a few seconds after the lab starts: wait until it answers and kcadm.sh is signed in (configs/idp.sh)
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
id=$(kcadm.sh get clients -r harbor -q clientId=app1 --fields id --format csv --noquotes 2>/dev/null)
[ -n "$id" ] || id=$(kcadm.sh create clients -r harbor -i -s clientId=app1 -s name="app1 (intranet)" -s protocol=openid-connect \
  -s publicClient=false -s secret=app1-Lab-Secret-2026 -s standardFlowEnabled=true -s implicitFlowEnabled=false \
  -s directAccessGrantsEnabled=false -s serviceAccountsEnabled=false -s 'redirectUris=["http://sso-web--app1--80.localhost:8081/redirect_uri"]' \
  -s 'webOrigins=["http://sso-web--app1--80.localhost:8081"]' -s 'attributes."pkce.code.challenge.method"=S256')
gid=$(kcadm.sh get client-scopes -r harbor --fields id,name --format csv --noquotes | grep ',groups$' | cut -d, -f1)
kcadm.sh update "clients/$id/default-client-scopes/$gid" -r harbor
