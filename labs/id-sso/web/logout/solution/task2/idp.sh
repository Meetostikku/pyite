# back-channel logout: when a session ends at Keycloak, it posts a signed logout token to app1 (by its lab name)
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
id=$(kcadm.sh get clients -r harbor -q clientId=app1 --fields id --format csv --noquotes)
kcadm.sh update "clients/$id" -r harbor -s frontchannelLogout=false \
  -s 'attributes."backchannel.logout.url"=http://app1/redirect_uri?logout=backchannel' \
  -s 'attributes."backchannel.logout.session.required"=true'
