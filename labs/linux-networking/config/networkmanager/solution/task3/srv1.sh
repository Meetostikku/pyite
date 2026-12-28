nmcli connection delete backend >/dev/null 2>&1
nmcli connection add type ethernet con-name backend ifname eth2 \
  ipv4.method manual ipv4.addresses 192.168.3.10/24 ipv4.routes "10.30.0.0/24 192.168.3.1" ipv6.method disabled
nmcli connection up backend
