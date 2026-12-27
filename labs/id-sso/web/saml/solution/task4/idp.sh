# IdP-initiated sign-in for app2: Keycloak's page .../protocol/saml/clients/app2 signs the person in and sends
# app2 an assertion it never asked for, with the POST binding; RelayState /whoami says where app2 goes next
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
id=$(kcadm.sh get clients -r harbor -q clientId=http://sso-web--app2--80.localhost:8081/mellon/metadata --fields id --format csv --noquotes)
kcadm.sh update "clients/$id" -r harbor -s 'attributes."saml_idp_initiated_sso_url_name"=app2' \
  -s 'attributes."saml_idp_initiated_sso_relay_state"=/whoami'
