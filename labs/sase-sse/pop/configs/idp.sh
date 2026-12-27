# idp: the company's identity provider (IdP), Keycloak 26.8.4 (pyite/keycloak, the Identity area's image) with its
# base realm harbor: users alice (group staff), bob (ops), carol (helpdesk) and dave (contractors). It sits at a
# hosting provider on the Internet, as a cloud sign-in service would (198.51.100.18/30, its router is inet).
# Keycloak listens on port 8081 and its issuer is its PYITE web page, http://sse-pop--idp--8081.localhost:8081:
# a browser reaches that name through PYITE's web proxy, and inside the lab pop1 resolves the same name to this
# node (configs/pop1.sh), so the issuer is one URL everywhere (OpenID Connect requires it to match exactly).
# wait for the lab's link (containerlab attaches it after the container starts)
for _ in {1..120}; do ip link show eth1 >/dev/null 2>&1 && break; sleep 0.5; done
ip link set eth1 mtu 1500
ip addr add 198.51.100.18/30 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 198.51.100.17
# lab plumbing, in the background once Keycloak answers: kcadm.sh (Keycloak's admin command line) signed in as the
# master realm's administrator, admin / Admin-Lab-2026 (lab-only), and the realm's one app for this module: the
# identity-aware proxy on pop1, client `pomerium` (OpenID Connect, confidential, the code flow only, one exact
# redirect URI on its sign-in page, the realm's groups scope). Its secret is a lab-only test value.
setsid bash -c 'for i in $(seq 180); do
  (exec 3<>/dev/tcp/127.0.0.1/8081 && printf "GET /realms/harbor HTTP/1.0\r\n\r\n" >&3 && cat <&3) 2>/dev/null | grep -q "\"realm\"" && break
  sleep 1
done
kcadm.sh config credentials --server http://127.0.0.1:8081 --realm master --user admin --password Admin-Lab-2026 >/tmp/kcadm-login.log 2>&1
id=$(kcadm.sh get clients -r harbor -q clientId=pomerium --fields id --format csv --noquotes 2>/dev/null)
[ -n "$id" ] || id=$(kcadm.sh create clients -r harbor -i -s clientId=pomerium -s name="Pomerium (the PoP'"'"'s access proxy)" \
  -s protocol=openid-connect -s publicClient=false -s secret=Pomerium-Lab-Secret-2026 -s standardFlowEnabled=true \
  -s implicitFlowEnabled=false -s directAccessGrantsEnabled=false -s serviceAccountsEnabled=false \
  -s "redirectUris=[\"https://sse-pop--pop1--8443.localhost:8081/oauth2/callback\"]")
gid=$(kcadm.sh get client-scopes -r harbor --fields id,name --format csv --noquotes | grep ",groups\$" | cut -d, -f1)
kcadm.sh update "clients/$id/default-client-scopes/$gid" -r harbor
touch /tmp/idp-ready' >/tmp/idp-init.log 2>&1 < /dev/null &
true
