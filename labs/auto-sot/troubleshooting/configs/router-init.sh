#!/bin/sh
# r1–r3's management plane: an address on the lab LAN (eth1), OpenSSH on it, and the automation account netops.
# The address is set in the Linux kernel, not in FRR, like a management port the routing configuration never
# touches: a bad push from Ansible can't cut ctl off. FRR starts from configs/rN.conf, the configuration the last
# successful run of site.yml left on each router.
n=$(hostname | tr -dc 0-9)                 # r1 -> 1
ip addr add 192.168.0.$n/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip route del default dev eth0 2>/dev/null
# netops: key logins only (no password at all); may run vtysh (frrvty) and read FRR's files (frr)
adduser -D -s /bin/sh netops 2>/dev/null
sed -i 's/^netops:!/netops:*/' /etc/shadow
addgroup netops frrvty 2>/dev/null; addgroup netops frr 2>/dev/null
mkdir -p /home/netops/.ssh
# a test key pair for this lab series only: ctl holds the private half
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDmOJ9I+XHX2I3vL9mF8oWMqfMg/WNDBuwGJkyqCnr3x netops@ctl' > /home/netops/.ssh/authorized_keys
chown -R netops:netops /home/netops/.ssh; chmod 700 /home/netops/.ssh; chmod 600 /home/netops/.ssh/authorized_keys
# where Ansible puts the configuration it renders for this router; frr-reload.py logs to /var/log/frr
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
