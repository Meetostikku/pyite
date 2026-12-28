# RP-initiated logout: app1 may send people back to its home page after Keycloak has signed them out
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
id=$(kcadm.sh get clients -r harbor -q clientId=app1 --fields id --format csv --noquotes)
kcadm.sh update "clients/$id" -r harbor -s 'attributes."post.logout.redirect.uris"=http://sso-web--app1--80.localhost:8081/'
