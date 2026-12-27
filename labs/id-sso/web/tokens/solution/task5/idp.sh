# batch1: a nightly job with no person behind it. A confidential client whose service account gets tokens with
# the client credentials grant, and an audience mapper so those tokens name api1
for i in $(seq 100); do [ -e /tmp/idp-ready ] && break; sleep 1; done
kcadm.sh get clients -r harbor -q clientId=batch1 --fields id --format csv --noquotes 2>/dev/null | grep -q . || \
  kcadm.sh create clients -r harbor -s clientId=batch1 -s 'name=batch1 (nightly job)' -s protocol=openid-connect \
    -s publicClient=false -s secret=batch1-Lab-Secret-2026 -s serviceAccountsEnabled=true \
    -s standardFlowEnabled=false -s implicitFlowEnabled=false -s directAccessGrantsEnabled=false
bid=$(kcadm.sh get clients -r harbor -q clientId=batch1 --fields id --format csv --noquotes)
kcadm.sh get "clients/$bid/protocol-mappers/models" -r harbor --fields name 2>/dev/null | grep -q '"api1 audience"' || \
  kcadm.sh create "clients/$bid/protocol-mappers/models" -r harbor -s 'name=api1 audience' -s protocol=openid-connect \
    -s protocolMapper=oidc-audience-mapper -s 'config."included.client.audience"=api1' \
    -s 'config."access.token.claim"=true' -s 'config."id.token.claim"=false'
