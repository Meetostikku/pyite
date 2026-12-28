# home: alice's laptop at home, on a home broadband line (203.0.113.10/30, its router is inet). It has an
# OpenZiti tunneler; the ztna lab enrolls it.
# wait for the lab's link (containerlab attaches it after the container starts)
for _ in $(seq 120); do ip link show eth1 >/dev/null 2>&1 && break; sleep 0.5; done
ip link set eth1 mtu 1500
ip addr add 203.0.113.10/30 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 203.0.113.9
printf 'nameserver 192.0.2.53\n' > /etc/resolv.conf

# --- what sse-pop's tasks added, run once the controller answers ---
cat > /usr/local/sbin/pyite-ts-setup <<'SETUP'
#!/bin/bash
set -e
mkdir -p /etc/ziti && cd /etc/ziti
if [ ! -f alice.json ]; then
  ziti edge login zctl:1280 -u admin -p Lab-Ziti-2026 -y >/dev/null
  ziti edge list identities 'name="alice"' | grep -q alice || ziti edge create identity alice -a staff -o alice.jwt
  ziti edge enroll alice.jwt -o alice.json
fi
systemctl is-active --quiet ziti-proxy || \
  systemd-run --unit=ziti-proxy ziti tunnel proxy -i /etc/ziti/alice.json hr-app:8080
# The tunneler opens 8080 once the controller has given it hr-app. One started while the controller was still
# settling never did in a Mac run (#1803), so give it 40 s, then stop it: the loop below starts it again.
for _ in $(seq 20); do (exec 3<>/dev/tcp/127.0.0.1/8080) 2>/dev/null && exit 0; sleep 2; done
systemctl stop ziti-proxy; systemctl reset-failed ziti-proxy 2>/dev/null || true
exit 1

SETUP
chmod +x /usr/local/sbin/pyite-ts-setup
systemd-run --unit=pyite-ts-setup --collect bash -c 'for _ in $(seq 90); do /usr/local/sbin/pyite-ts-setup >>/var/log/pyite-ts-setup.log 2>&1 && break; sleep 4; done' >/dev/null 2>&1
