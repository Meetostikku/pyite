printf '# gw1 is the office router: forward IPv4 between its interfaces\nnet.ipv4.ip_forward = 1\n' > /etc/sysctl.d/90-forwarding.conf
sysctl -p /etc/sysctl.d/90-forwarding.conf
