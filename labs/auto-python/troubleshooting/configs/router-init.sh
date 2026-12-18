#!/bin/sh
# r1 and r2's management side: an address on the management LAN, OpenSSH on it, and the automation
# account netops. The address is set in the Linux kernel, not in FRR, like a management port that the
# routing configuration never touches.
n=$(hostname | tr -dc 0-9)                 # r1 -> 1
ip addr add 192.168.0.$n/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip route del default dev eth0 2>/dev/null
# netops: key logins only (no password at all); may run vtysh (group frrvty)
adduser -D -s /bin/sh netops
sed -i 's/^netops:!/netops:*/' /etc/shadow
addgroup netops frrvty
mkdir -p /home/netops/.ssh
# a test key pair for this lab only: ctl holds the private half
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIF8ZNGKqi4tjX+v3/sfLOjevF+7PPLoiR5TpoMzCoqPG netops@ctl' > /home/netops/.ssh/authorized_keys
chown -R netops:netops /home/netops/.ssh; chmod 700 /home/netops/.ssh; chmod 600 /home/netops/.ssh/authorized_keys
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
