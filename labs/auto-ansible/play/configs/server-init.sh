#!/bin/bash
# srv1 and srv2: the two web servers Ansible manages. Each gets its address on the management LAN, OpenSSH, and the
# account Ansible logs in with. Nothing else is set up: the series' playbooks do the rest.
n=$(hostname | tr -dc 0-9)                 # srv1 -> 1
ip addr add 192.168.0.2$n/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip -6 route del default dev eth0 2>/dev/null
# The site has no Internet: Debian's own servers stay configured but switched off (sources.list(5), "Enabled").
# ctl's lab repository is added by the first lab's playbook.
grep -q '^Enabled:' /etc/apt/sources.list.d/debian.sources || sed -i '/^Types:/a Enabled: no' /etc/apt/sources.list.d/debian.sources
# ansible: the account ctl logs in with. A test password for this lab series only (ctl keeps it). It may run any
# command as root through sudo, after giving its password again (become).
id ansible >/dev/null 2>&1 || useradd -m -s /bin/bash ansible
echo 'ansible:srv-lab-pw' | chpasswd
echo 'ansible ALL=(ALL) ALL' > /etc/sudoers.d/ansible
chmod 440 /etc/sudoers.d/ansible
cat > /etc/ssh/sshd_config.d/pyite.conf <<CONF
ListenAddress 192.168.0.2$n
PasswordAuthentication yes
PermitRootLogin no
CONF
systemctl start ssh.service
