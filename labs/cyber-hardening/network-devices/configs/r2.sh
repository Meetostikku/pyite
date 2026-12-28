# r2 is FRR on Alpine Linux: its management services are the Linux ones
# --- SSH: as the image ships it, plus root and password logins, the way a quick setup leaves it
ssh-keygen -A >/dev/null
adduser -D -s /bin/sh alex && addgroup alex frrvty
sed -i 's/^alex:!:/alex:*:/' /etc/shadow   # no password, but not locked: sshd refuses a locked account even with a key
mkdir -p /home/alex/.ssh
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEXZkw2sSNrOdfetMQNtJuV9hFkiebp490rF+9nkkc0C alex@admin' > /home/alex/.ssh/authorized_keys
chown -R alex:alex /home/alex/.ssh && chmod 700 /home/alex/.ssh && chmod 600 /home/alex/.ssh/authorized_keys
echo 'root:r2-lab-pass' | chpasswd
# the same key opens root's account too, one more shortcut of the quick setup (sshd must refuse it after Task 3)
mkdir -p /root/.ssh && cp /home/alex/.ssh/authorized_keys /root/.ssh/authorized_keys
chown -R root:root /root/.ssh && chmod 700 /root/.ssh && chmod 600 /root/.ssh/authorized_keys
cat > /etc/ssh/sshd_config.d/10-setup.conf <<'CONF'
PermitRootLogin yes
PasswordAuthentication yes
CONF
/usr/sbin/sshd
# --- SNMP: net-snmp with the community everyone tries first
mkdir -p /etc/snmp
cat > /etc/snmp/snmpd.conf <<'CONF'
agentaddress udp:161
rocommunity public
sysname r2
CONF
snmpd -Lf /var/log/snmpd.log -p /run/snmpd.pid
