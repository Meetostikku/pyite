#!/bin/sh
# r1–r3's management plane: an address on the management LAN, OpenSSH on it, and an automation
# account. The address is set in the Linux kernel, not in FRR, like a management port that the
# routing configuration never touches: a bad push from Ansible can't cut Ansible off.
n=$(hostname | tr -dc 0-9)                 # r1 -> 1
ip addr add 192.168.0.$n/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip route del default dev eth0 2>/dev/null
# netops: key logins only (no password at all); may run vtysh (frrvty) and read FRR's files (frr)
adduser -D -s /bin/sh netops
sed -i 's/^netops:!/netops:*/' /etc/shadow
addgroup netops frrvty; addgroup netops frr
mkdir -p /home/netops/.ssh
# a test key pair for this lab series only: controller holds the private half
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDmOJ9I+XHX2I3vL9mF8oWMqfMg/WNDBuwGJkyqCnr3x netops@controller' > /home/netops/.ssh/authorized_keys
chown -R netops:netops /home/netops/.ssh; chmod 700 /home/netops/.ssh; chmod 600 /home/netops/.ssh/authorized_keys
# where Ansible puts the configuration it renders for this router
mkdir -p /etc/frr/intended && chown netops:frr /etc/frr/intended
# frr-reload.py writes its log and scratch files here; netops (group frr) runs it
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
