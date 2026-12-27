# cust1: the shop's customers. Every 15 s one of them places an order with a payment provider's published
# test card number (never a real card) and a fake example.com address.
ip link set eth1 mtu 1500
ip addr add 192.168.40.20/24 dev eth1
cat > /usr/local/bin/customers <<'SH'
#!/bin/bash
m=(dana.ortiz lee.park sam.okafor jo.marsh)
c=(4111111111111111 5555555555554444 4242424242424242 4000000000000002)
while :; do
  i=$((RANDOM % 4)); j=$((RANDOM % 4))
  curl -s -m 3 -o /dev/null -d "email=${m[$i]}@example.com&pan=${c[$j]}&amount=$((RANDOM % 80 + 5)).50" \
    http://192.168.40.10:8080/order
  sleep 15
done
SH
chmod 755 /usr/local/bin/customers
systemd-run --unit=customers --property=Restart=always /usr/local/bin/customers >/dev/null 2>&1
true
