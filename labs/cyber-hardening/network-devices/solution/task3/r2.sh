# Task 3, the Linux side of r2: SSH, syslog, SNMP and NTP are Linux daemons on an FRR router
# SSH: keys only, no root, the notice before login
echo 'Authorized use only. Activity on this device is monitored and recorded.' > /etc/issue.net
cat > /etc/ssh/sshd_config.d/10-setup.conf <<'CONF'
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
Banner /etc/issue.net
CONF
sshd -t && kill -HUP "$(cat /run/sshd.pid)"
# syslog: BusyBox syslogd keeps a local copy (-L) and sends every message to noc (-R)
pkill -x syslogd 2>/dev/null; for i in $(seq 50); do pgrep -x syslogd >/dev/null || break; sleep 0.2; done; syslogd -L -R 192.168.3.10
logger -t baseline "r2 now logs to noc"
# SNMP: one SNMPv3 user with authentication and privacy, no community
pkill -x snmpd 2>/dev/null; sleep 1
cat > /etc/snmp/snmpd.conf <<'CONF'
agentaddress udp:161
sysname r2
createUser mon SHA-256 mon-auth-pass AES mon-priv-pass
rouser mon priv
CONF
snmpd -Lf /var/log/snmpd.log -p /run/snmpd.pid
# NTP: follow noc; -x because a container can't set the clock it shares with the host
pkill -x chronyd 2>/dev/null; for i in $(seq 50); do pgrep -x chronyd >/dev/null || break; sleep 0.2; done
echo 'server 192.168.3.10 iburst' > /etc/chrony/r2.conf
chronyd -x -f /etc/chrony/r2.conf
