#!/bin/bash
# srv1 and srv2: the team's two web servers, as Ansible left them after its runs so far. Each gets its address,
# OpenSSH and the account Ansible logs in with, then the site as the playbook writes it.
n=$(hostname | tr -dc 0-9)                 # srv1 -> 1
ip addr add 192.168.0.2$n/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip -6 route del default dev eth0 2>/dev/null
grep -q '^Enabled:' /etc/apt/sources.list.d/debian.sources || sed -i '/^Types:/a Enabled: no' /etc/apt/sources.list.d/debian.sources
id ansible >/dev/null 2>&1 || useradd -m -s /bin/bash ansible
echo 'ansible:srv-lab-pw' | chpasswd          # a test password for this lab only (Vault-encrypted on ctl)
echo 'ansible ALL=(ALL) ALL' > /etc/sudoers.d/ansible; chmod 440 /etc/sudoers.d/ansible
printf 'ListenAddress 192.168.0.2%s\nPasswordAuthentication yes\nPermitRootLogin no\n' $n > /etc/ssh/sshd_config.d/pyite.conf
systemctl start ssh.service
# the site, as site.yml renders it for this host
getent group webadmins >/dev/null || groupadd webadmins
id webadmin >/dev/null 2>&1 || useradd -m -s /bin/bash -c 'Web site administrator' -G webadmins webadmin
install -d -o webadmin -g webadmins -m 2775 /var/www/site
site() { printf '<h1>%s</h1>\n<p>Served by %s</p>\n' "$1" "$(hostname)" > /var/www/site/index.html
         chown webadmin:webadmins /var/www/site/index.html; chmod 664 /var/www/site/index.html; }
conf() { printf '# Ansible managed\nserver {\n    listen %s;\n    root /var/www/site;\n    index index.html;\n}\n' "$1" > /etc/nginx/conf.d/site.conf
         chmod 644 /etc/nginx/conf.d/site.conf; }
if [ "$n" = 1 ]; then
  site "Team web"
  conf 8080; systemctl enable --now nginx.service 2>/dev/null
  conf 8081
else
  site "Lab web"
  conf 8081; systemctl enable --now nginx.service 2>/dev/null
fi
true
