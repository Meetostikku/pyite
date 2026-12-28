#!/bin/sh
# r1 and r2's management plane: an address on the management LAN, OpenSSH on it, and an automation account.
# The address is set in the Linux kernel, not in FRR, like a management port the routing configuration never
# touches. BGP runs on eth2 and eth3 only.
n=$(hostname | tr -dc 0-9)                 # r1 -> 1
ip addr add 192.168.0.$n/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip route del default dev eth0 2>/dev/null
# netops: the account ctl's scripts log in with. A test password for this lab series only (it is also in
# ctl's /root/py/secrets.json). It may run vtysh (group frrvty).
adduser -D -s /bin/sh netops 2>/dev/null
echo 'netops:netops-lab-pw' | chpasswd 2>/dev/null
addgroup netops frrvty 2>/dev/null
ssh-keygen -A >/dev/null
cat > /etc/ssh/sshd_config <<CONF
ListenAddress 192.168.0.$n
PasswordAuthentication yes
KbdInteractiveAuthentication no
PermitRootLogin no
Subsystem sftp internal-sftp
CONF
/usr/sbin/sshd
