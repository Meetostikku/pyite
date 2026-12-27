# bast1: the jump host, on the office LAN and on the back LAN. It does not route between them.
ip link set eth1 mtu 1500
ip link set eth2 mtu 1500
ip addr add 192.168.1.30/24 dev eth1
ip addr add 10.0.2.1/24 dev eth2
sysctl -qw net.ipv4.ip_forward=0
mkdir -p /root/answers
id alice >/dev/null 2>&1 || useradd -m -s /bin/bash alice
echo 'alice:tulip-meadow-42' | chpasswd
ssh-keygen -A >/dev/null
systemctl enable --now ssh >/dev/null 2>&1
true
