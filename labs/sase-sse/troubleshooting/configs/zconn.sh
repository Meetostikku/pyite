# zconn: the ZTNA connector at head office (10.0.3.10/24, its router is hq). It dials out to the overlay and
# hosts services for it; nothing dials in. The ztna lab enrolls it and starts `ziti tunnel host`.
# wait for the lab's link (containerlab attaches it after the container starts)
for _ in $(seq 120); do ip link show eth1 >/dev/null 2>&1 && break; sleep 0.5; done
ip link set eth1 mtu 1500
ip addr add 10.0.3.10/24 dev eth1 2>/dev/null
ip link set eth1 up
ip route replace default via 10.0.3.1
printf 'nameserver 192.0.2.53\n' > /etc/resolv.conf

# --- what sse-pop's tasks added, run once the controller answers ---
cat > /usr/local/sbin/pyite-ts-setup <<'SETUP'
#!/bin/bash
set -e
mkdir -p /etc/ziti && cd /etc/ziti
if [ ! -f hq-connector.json ]; then
  ziti edge login zctl:1280 -u admin -p Lab-Ziti-2026 -y >/dev/null
  ziti edge list identities 'name="hq-connector"' | grep -q hq-connector || \
    ziti edge create identity hq-connector -a connector -o hq-connector.jwt
  ziti edge enroll hq-connector.jwt -o hq-connector.json
fi
systemctl is-active --quiet ziti-host || \
  systemd-run --unit=ziti-host ziti tunnel host -i /etc/ziti/hq-connector.json

SETUP
chmod +x /usr/local/sbin/pyite-ts-setup
systemd-run --unit=pyite-ts-setup --collect bash -c 'for _ in $(seq 90); do /usr/local/sbin/pyite-ts-setup >>/var/log/pyite-ts-setup.log 2>&1 && break; sleep 4; done' >/dev/null 2>&1
