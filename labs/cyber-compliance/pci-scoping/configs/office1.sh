# office1: the manager's office computer. It browses the web, and every 20 s fetches pay1's sales report.
ip link set eth1 mtu 1500
ip addr add 192.168.30.10/24 dev eth1
ip route replace default via 192.168.30.1
mkdir -p /root/evidence
systemd-run --unit=office --property=Restart=always /bin/bash -c \
  'while :; do curl -s -m 3 -o /dev/null http://192.168.20.10:8080/report; curl -s -m 3 -o /dev/null http://203.0.113.10/; sleep 20; done' >/dev/null 2>&1
true
