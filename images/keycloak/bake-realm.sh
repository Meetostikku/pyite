#!/bin/bash
# Runs once, at image build time: start Keycloak on its dev-file database, import the base realm harbor
# (realm-harbor.json), add what an import file can't add without replacing Keycloak's built-in client scopes
# (the `groups` scope), then stop. The database is kept in the image, so a lab start imports nothing.
set -euo pipefail
KC=/opt/keycloak/bin
"$KC/kc.sh" start --optimized --import-realm --http-enabled=true --hostname-strict=false >/tmp/bake.log 2>&1 &
pid=$!
for _ in $(seq 180); do
  if (exec 3<>/dev/tcp/127.0.0.1/8080 && printf 'GET /realms/harbor/.well-known/openid-configuration HTTP/1.0\r\n\r\n' >&3 && cat <&3) 2>/dev/null | grep -q '"issuer"'; then break; fi
  sleep 1
done
K() { "$KC/kcadm.sh" "$@" --config /tmp/kcadm.config; }
K config credentials --server http://127.0.0.1:8080 --realm master --user "$KC_BOOTSTRAP_ADMIN_USERNAME" --password "$KC_BOOTSTRAP_ADMIN_PASSWORD"
# the base realm's client scope `groups`: a group-membership mapper, claim `groups`, short names; a client adds it
sid=$(K create client-scopes -r harbor -s name=groups -s protocol=openid-connect \
  -s 'description=The user'"'"'s groups, as short names, in a groups claim' \
  -s 'attributes."include.in.token.scope"=true' -s 'attributes."display.on.consent.screen"=false' -i)
K create "client-scopes/$sid/protocol-mappers/models" -r harbor -s name=groups -s protocol=openid-connect \
  -s protocolMapper=oidc-group-membership-mapper -s 'config."full.path"=false' -s 'config."claim.name"=groups' \
  -s 'config."id.token.claim"=true' -s 'config."access.token.claim"=true' -s 'config."userinfo.token.claim"=true'
K get client-scopes -r harbor --fields name | grep -q '"profile"'
K get client-scopes -r harbor --fields name | grep -q '"groups"'
kill "$pid"; wait "$pid" || true
rm -f /tmp/kcadm.config /tmp/bake.log
