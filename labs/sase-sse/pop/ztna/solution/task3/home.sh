# Task 3: alice's laptop: an identity with the attribute staff, enrolled, the service on a local port (proxy mode)
mkdir -p /etc/ziti && cd /etc/ziti
if [ ! -f alice.json ]; then
  ziti edge login zctl:1280 -u admin -p Lab-Ziti-2026 -y >/dev/null
  ziti edge list identities 'name="alice"' | grep -q alice || ziti edge create identity alice -a staff -o alice.jwt
  ziti edge enroll alice.jwt -o alice.json
fi
systemctl is-active --quiet ziti-proxy || \
  systemd-run --unit=ziti-proxy ziti tunnel proxy -i /etc/ziti/alice.json hr-app:8080
