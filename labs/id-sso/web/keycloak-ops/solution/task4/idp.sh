# Keycloak asks for HTTPS on requests from addresses outside the private ranges (Require SSL: external)
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
kcadm.sh update realms/harbor -s sslRequired=external
