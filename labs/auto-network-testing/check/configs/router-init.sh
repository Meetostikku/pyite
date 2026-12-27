#!/bin/sh
# The management plane of every router, production (r1-r3) and twin (t1-t3): an address on the lab LAN (eth1),
# OpenSSH on it, and the automation account netops. The address is set in the Linux kernel, not in FRR, like a
# management port the routing configuration never touches: a bad deploy can't cut ctl off.
# r1 -> 192.168.0.1, t1 -> 192.168.0.11: the twin's routers differ from production only here and in their hostname.
h=$(hostname); n=$(echo "$h" | tr -dc 0-9)
case $h in t*) n=$((n + 10)) ;; esac
ip addr add 192.168.0.$n/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip route del default dev eth0 2>/dev/null
# lan0 stands in for the site's own LAN (the switch port the plant or reservoir network hangs off): a dummy
# interface, always up. Its address, if the site has one, comes from NetBox through FRR.
ip link add lan0 type dummy 2>/dev/null
ip link set lan0 up
# netops: key logins only (no password at all); may run vtysh (frrvty) and read FRR's files (frr)
adduser -D -s /bin/sh netops 2>/dev/null
sed -i 's/^netops:!/netops:*/' /etc/shadow
addgroup netops frrvty 2>/dev/null; addgroup netops frr 2>/dev/null
mkdir -p /home/netops/.ssh
# a test key pair for this lab only: ctl holds the private half
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDmOJ9I+XHX2I3vL9mF8oWMqfMg/WNDBuwGJkyqCnr3x netops@ctl' > /home/netops/.ssh/authorized_keys
chown -R netops:netops /home/netops/.ssh; chmod 700 /home/netops/.ssh; chmod 600 /home/netops/.ssh/authorized_keys
# where deploy.py puts the configuration it renders from NetBox; frr-reload.py logs to /var/log/frr
mkdir -p /etc/frr/intended && chown netops:frr /etc/frr/intended
mkdir -p /var/log/frr && chown frr:frr /var/log/frr && chmod 775 /var/log/frr /var/run/frr
ssh-keygen -A >/dev/null
cat > /etc/ssh/sshd_config <<CONF
ListenAddress 192.168.0.$n
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
PermitRootLogin no
Subsystem sftp internal-sftp
CONF
/usr/sbin/sshd
true
