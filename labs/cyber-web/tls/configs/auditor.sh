# auditor: a Debian machine on the internet side with testssl.sh, the assessor's tool, to check the shop's
# TLS from outside as any visitor would see it.
#   eth1 192.168.2.10/24, gateway fw1
ip link set eth1 mtu 1500
ip addr add 192.168.2.10/24 dev eth1
ip route add default via 192.168.2.1
grep -q 'shop.pyite.lab' /etc/hosts || printf '192.168.10.10 shop.pyite.lab\n192.168.3.10 ca.pyite.lab\n' >> /etc/hosts
install -d -m 700 /etc/pyite /root/reports
setsid sh -c 'for i in $(seq 120); do
  curl -sfk -m 3 https://ca.pyite.lab/roots.pem -o /etc/pyite/root.crt.new && grep -q BEGIN /etc/pyite/root.crt.new && break; sleep 1
done; mv /etc/pyite/root.crt.new /etc/pyite/root.crt
cp /etc/pyite/root.crt /usr/local/share/ca-certificates/pyite-lab-root.crt; update-ca-certificates >/dev/null 2>&1' </dev/null >/dev/null 2>&1 &
