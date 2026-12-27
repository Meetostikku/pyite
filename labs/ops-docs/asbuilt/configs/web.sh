#!/bin/bash
# web1 and web2: the shop, Copperleaf Outfitters. Each serves the same site on its own address in its shop LAN
# (web1 198.51.100.10 behind core1, web2 198.51.100.74 behind core2): / is the shop's front page, /healthz answers
# "ok" while nginx serves. There is no shared address: the shop is up for a customer when either answers.
# They run no lldpd (pyite/linux has none): discovery finds them through the cores' neighbor tables.
# --- files this node needs, copied in by configs/embed.py from their one copy in configs/ (do not edit below)
# @embed keys/you.pub /opt/copperleaf/keys/you.pub 644
mkdir -p /opt/copperleaf/keys
cat > /opt/copperleaf/keys/you.pub <<'EOF_YOU_PUB'
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKo45n8OjCVLHGXHvs11IShmX1Kbm0hebkeADmadvT0a you@ctl (lab test key)
EOF_YOU_PUB
chmod 644 /opt/copperleaf/keys/you.pub
# @end
# @embed keys/ci.pub /opt/copperleaf/keys/ci.pub 644
mkdir -p /opt/copperleaf/keys
cat > /opt/copperleaf/keys/ci.pub <<'EOF_CI_PUB'
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINXk4wvb+fsd8aongHN71B1mYNMvFwVtHvzDWZ7Vs1e2 ci@git (lab test key)
EOF_CI_PUB
chmod 644 /opt/copperleaf/keys/ci.pub
# @end
# --- end of the copied files
n=$(hostname | tr -dc 0-9)                 # web1 -> 1
case $n in 1) addr=198.51.100.10; gw=198.51.100.1 ;; *) addr=198.51.100.74; gw=198.51.100.65 ;; esac
ip addr add 192.168.0.3$n/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip addr add $addr/26 dev eth2 2>/dev/null
ip link set eth2 up
ip -6 route del default dev eth0 2>/dev/null
ip route replace default via $gw dev eth2
ping -c 2 -W 1 $gw >/dev/null 2>&1   # the core learns web's address (its neighbor table: what discovery reads)
# OpenSSH for the docs collector: netops (key logins only) may read addresses; you on ctl and the runner on git
id netops >/dev/null 2>&1 || useradd -m -s /bin/bash netops
mkdir -p /home/netops/.ssh
cat /opt/copperleaf/keys/you.pub /opt/copperleaf/keys/ci.pub > /home/netops/.ssh/authorized_keys
chown -R netops:netops /home/netops/.ssh; chmod 700 /home/netops/.ssh; chmod 600 /home/netops/.ssh/authorized_keys
mkdir -p /etc/ssh/sshd_config.d
printf 'ListenAddress 192.168.0.3%s\nPasswordAuthentication no\nKbdInteractiveAuthentication no\nPermitRootLogin no\n' "$n" > /etc/ssh/sshd_config.d/pyite.conf
systemctl start ssh.service 2>/dev/null
# no package downloads at run time: the lab is offline
grep -q '^Enabled:' /etc/apt/sources.list.d/debian.sources 2>/dev/null || sed -i '/^Types:/a Enabled: no' /etc/apt/sources.list.d/debian.sources 2>/dev/null
mkdir -p /var/www/shop
cat > /var/www/shop/index.html <<HTML
<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><title>Copperleaf Outfitters</title></head>
<body><h1>Copperleaf Outfitters</h1><p>Outdoor gear since 1998. Served by $(hostname).</p></body></html>
HTML
rm -f /etc/nginx/sites-enabled/default
cat > /etc/nginx/conf.d/shop.conf <<CONF
server {
    listen $addr:80;
    root /var/www/shop;
    index index.html;
    # the health check the customer probes ask every second
    location = /healthz {
        default_type text/plain;
        return 200 "ok\n";
    }
}
CONF
systemctl enable --now nginx.service 2>/dev/null
systemctl reload nginx.service 2>/dev/null
true
