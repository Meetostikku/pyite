# idp: Keycloak 26.8.4 (pyite/keycloak), the office's identity provider, with the base realm harbor: users
# alice, bob, carol and dave, groups, no apps yet. The node's command (pyite-keycloak-start) starts Keycloak;
# this script gives it its LAN address and signs kcadm.sh in as the lab's administrator once Keycloak answers.
# Browser pages: the admin console and each user's account console, through PYITE's web proxy (series web:).
ip link set eth1 mtu 1500
ip addr add 10.50.0.10/24 dev eth1
# lab plumbing: kcadm.sh (Keycloak's admin command line) signed in as the master realm's administrator,
# admin / Admin-Lab-2026 (lab-only), so `kcadm.sh get ...` works in the node's terminal and its views
setsid bash -c 'for i in $(seq 180); do
  (exec 3<>/dev/tcp/127.0.0.1/8080 && printf "GET /realms/harbor HTTP/1.0\r\n\r\n" >&3 && cat <&3) 2>/dev/null | grep -q "\"realm\"" && break
  sleep 1
done
kcadm.sh config credentials --server http://127.0.0.1:8080 --realm master --user admin --password Admin-Lab-2026 >/tmp/kcadm-login.log 2>&1
touch /tmp/idp-ready' >/dev/null 2>&1 < /dev/null &
true
