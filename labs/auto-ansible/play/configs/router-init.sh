#!/bin/sh
# r1's management plane: an address on the management LAN, OpenSSH on it, and the account Ansible logs in with.
# The address is set in the Linux kernel, not in FRR, so no change Ansible pushes to FRR can cut Ansible off.
ip addr add 192.168.0.1/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip route del default dev eth0 2>/dev/null
# ansible: its login shell is vtysh, so an SSH login lands straight at FRR's prompt, which is what the frr.frr
# collection's network_cli connection expects. A test password for this lab series only (ctl keeps it, Vault-encrypted
# from ans-play-vault on). Group frrvty may run vtysh.
grep -q '^/usr/bin/vtysh$' /etc/shells || echo /usr/bin/vtysh >> /etc/shells
adduser -D -s /usr/bin/vtysh ansible 2>/dev/null
echo 'ansible:frr-lab-pw' | chpasswd 2>/dev/null
addgroup ansible frrvty 2>/dev/null
ssh-keygen -A >/dev/null
cat > /etc/ssh/sshd_config <<CONF
ListenAddress 192.168.0.1
PasswordAuthentication yes
KbdInteractiveAuthentication no
PermitRootLogin no
Subsystem sftp internal-sftp
CONF
/usr/sbin/sshd
