nmcli connection modify lan ipv6.method manual ipv6.addresses 2001:db8:1::10/64 ipv6.gateway 2001:db8:1::1
nmcli connection up lan
