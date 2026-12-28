#!/bin/sh
# edge1, edge2, core1, core2: the management plane. An address on the ops LAN (192.168.0.0/24), OpenSSH on that
# address only, and the account netops, whose login shell is vtysh: `ssh edge2 'show bgp summary'` runs the command
# in FRR and prints its output. The address is set in the Linux kernel, not in FRR, like a management port the routing
# configuration never touches, so no change made through it can cut it off.
h=$(hostname)
case $h in edge1) n=1 ;; edge2) n=2 ;; core1) n=3 ;; core2) n=4 ;; *) exit 0 ;; esac
ip addr add 192.168.0.$n/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip route del default dev eth0 2>/dev/null
# netops: key logins only (no password at all); group frrvty may run vtysh
grep -q '^/usr/bin/vtysh$' /etc/shells || echo /usr/bin/vtysh >> /etc/shells
id netops >/dev/null 2>&1 || adduser -D -s /usr/bin/vtysh netops
sed -i 's/^netops:!/netops:*/' /etc/shadow
addgroup netops frrvty 2>/dev/null
mkdir -p /home/netops/.ssh
# who may log in: you on ctl (root's key there), sam on ctl (rb-follow runs runbooks as him) and the pipeline on
# git (the runner's account ci). Test key pairs for
# this lab series only: ctl and git hold the private halves.
cat > /home/netops/.ssh/authorized_keys <<'KEYS'
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOG883+Z43261+t1tCxrIS9hrYDivyekJUsbb5O/n2cC you@ctl (lab test key)
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJFYUXj1dYGMKlloz4XvdvvDWnZSu4wHgHzrrC1obgOb ci@git (lab test key)
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIM4LiOpCzmTvwTr6/dD5mhe2TOciyKCdirHln+Y6Y07T sam@ctl (lab test key)
KEYS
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
