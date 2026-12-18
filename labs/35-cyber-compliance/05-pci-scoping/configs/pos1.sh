# pos1: a till in the shop. Every 10 s it sends a card payment (a payment provider's published test card
# number, never a real card) to pay1.
ip link set eth1 mtu 1500
ip addr add 192.168.21.10/24 dev eth1
ip route replace default via 192.168.21.1
systemd-run --unit=till --property=Restart=always /bin/bash -c \
  'while :; do curl -sk -m 3 -o /dev/null -d "pan=4111111111111111&amount=12.50" https://192.168.20.10:8443/pay; sleep 10; done' >/dev/null 2>&1
true
