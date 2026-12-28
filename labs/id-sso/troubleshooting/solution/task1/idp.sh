# Keycloak's record of app1: the redirect URI app1 sends, exactly
# the office's apps are set up in the background after Keycloak starts (configs/idp.sh): wait for that
for i in $(seq 90); do [ -e /tmp/apps-ready ] && break; sleep 1; done
for try in $(seq 4); do
  id=$(kcadm.sh get clients -r harbor -q clientId=app1 --fields id --format csv --noquotes 2>/dev/null | grep -E '^[0-9a-f-]{36}$')
  [ -n "$id" ] && break; sleep 2
done
[ -n "$id" ] || { echo "no client app1 in realm harbor"; exit 1; }
kcadm.sh update "clients/$id" -r harbor -s 'redirectUris=["http://sso-troubleshooting--app1--80.localhost:8081/redirect_uri"]'
