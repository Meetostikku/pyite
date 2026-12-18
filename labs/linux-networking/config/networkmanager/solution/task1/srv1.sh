nmcli connection delete lan >/dev/null 2>&1
nmcli connection add type ethernet con-name lan ifname eth1 \
  ipv4.method manual ipv4.addresses 192.168.1.10/24 ipv4.gateway 192.168.1.1
nmcli connection up lan
