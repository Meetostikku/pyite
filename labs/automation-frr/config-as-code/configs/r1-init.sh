# r1's management plane: OpenSSH on the management port eth0 and on the automation LAN, key logins
# only. The automation account netops may run vtysh (group frrvty); ci's key is already trusted.
ip route del default dev eth0 2>/dev/null
mgmt=$(ip -4 -o addr show dev eth0 | awk '{split($4, a, "/"); print a[1]; exit}')
adduser -D -s /bin/sh netops
sed -i 's/^netops:!/netops:*/' /etc/shadow   # no password at all, but not "locked": key logins only
addgroup netops frrvty; addgroup netops frr
mkdir -p /home/netops/.ssh
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKSdruR2VEcFdxBmOeNoTFh7Kokr+fM7Crcp1TYRdcdn netops@ci' > /home/netops/.ssh/authorized_keys
chown -R netops:netops /home/netops/.ssh; chmod 700 /home/netops/.ssh; chmod 600 /home/netops/.ssh/authorized_keys
ssh-keygen -A >/dev/null
cat > /etc/ssh/sshd_config <<CONF
ListenAddress $mgmt
ListenAddress 192.168.1.1
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
PermitRootLogin no
CONF
# zebra puts 192.168.1.1 on eth1 once FRR has read its config: wait for it, or sshd can't bind
for i in $(seq 30); do ip -4 addr show dev eth1 | grep -q 192.168.1.1 && break; sleep 1; done
/usr/sbin/sshd
