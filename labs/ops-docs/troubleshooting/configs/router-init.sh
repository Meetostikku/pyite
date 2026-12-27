#!/bin/sh
# edge1, edge2, core1, core2: the management plane. An address on the ops LAN (192.168.0.0/24), OpenSSH on that
# address only, and the account netops (key logins only), which may run FRR's vtysh (group frrvty) and ask lldpd
# for its neighbors (lldpcli, through lldpd's socket). The address is set in the Linux kernel, not in FRR, like a
# management port the routing configuration never touches, so no change made through it can cut it off.
h=$(hostname)
case $h in edge1) n=1 ;; edge2) n=2 ;; core1) n=3 ;; core2) n=4 ;; *) exit 0 ;; esac
ip addr add 192.168.0.$n/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip route del default dev eth0 2>/dev/null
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
id netops >/dev/null 2>&1 || adduser -D -s /bin/sh netops
sed -i 's/^netops:!/netops:*/' /etc/shadow
addgroup netops frrvty 2>/dev/null; addgroup netops frr 2>/dev/null
# lldpd (started by the image on every port but eth0 and lo) reads /etc/lldpd.conf and /etc/lldpd.d/*.conf, lldpcli
# commands, at every start. Copperleaf's file names each port by its interface name in the port ID (portidsubtype
# ifname), the name NetBox uses. lldpd is already running here, so its lines are applied once now; netops reads the socket.
mkdir -p /etc/lldpd.d
{ echo "# lldpd settings on $h (Copperleaf), run by lldpcli at every start of lldpd"
  echo "configure lldp portidsubtype ifname"
  [ "$h" = core2 ] && echo "configure system interface pattern eth1"; } > /etc/lldpd.d/copperleaf.conf
chmod 644 /etc/lldpd.d/copperleaf.conf
for i in $(seq 20); do lldpcli show configuration >/dev/null 2>&1 && break; sleep 0.5; done
grep -v '^#' /etc/lldpd.d/copperleaf.conf | while read -r line; do [ -n "$line" ] && lldpcli $line >/dev/null 2>&1; done
for g in _lldpd lldpd; do grep -q "^$g:" /etc/group && addgroup netops $g 2>/dev/null; done
chmod 666 /var/run/lldpd.socket /run/lldpd.socket 2>/dev/null
# who may log in: you on ctl and the docs pipeline's runner on git (account ci). Test key pairs for this lab only.
mkdir -p /home/netops/.ssh
cat /opt/copperleaf/keys/you.pub /opt/copperleaf/keys/ci.pub > /home/netops/.ssh/authorized_keys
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
true
