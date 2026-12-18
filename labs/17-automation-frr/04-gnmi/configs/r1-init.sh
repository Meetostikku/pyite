# r1's management plane: OpenSSH, listening only on the out-of-band management port eth0 for now.
# The automation account netops may run vtysh (group frrvty), so ssh netops@r1 "vtysh -c ..." is r1's API.
ip route del default dev eth0 2>/dev/null
mgmt=$(ip -4 -o addr show dev eth0 | awk '{split($4, a, "/"); print a[1]; exit}')
adduser -D -s /bin/sh netops
sed -i 's/^netops:!/netops:*/' /etc/shadow   # no password at all, but not "locked": key logins only
addgroup netops frrvty; addgroup netops frr
ssh-keygen -A >/dev/null
cat > /etc/ssh/sshd_config <<CONF
# r1's SSH server. It listens only where a ListenAddress line says.
ListenAddress $mgmt
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
PermitRootLogin no
CONF
/usr/sbin/sshd
