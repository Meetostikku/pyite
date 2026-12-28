# srv1: the site's web server in the DMZ (Debian 13, systemd), in the site's local time (America/Chicago).
# nginx serves the website, sshd lets the web team in with passwords, and rsyslog writes the auth and
# authpriv messages to /var/log/auth.log and sends them to siem over TCP.
# srv1 is the host of incident IR-2: the attacker's program and timer are still on it (they call c2 every
# 20 seconds), kept as they are until the forensics team has copied the disk.
ip link set eth1 mtu 1500
ip addr add 192.168.20.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace default via 192.168.20.1
ln -sf /usr/share/zoneinfo/America/Chicago /etc/localtime
echo America/Chicago > /etc/timezone

id deploy >/dev/null 2>&1 || useradd -m -s /bin/bash -c "Deploy account, web team" deploy
echo 'deploy:Kq7-harbour-lamp-29' | chpasswd
# OpenSSH 10 refuses an address that keeps failing (PerSourcePenalties); this site lowered the penalty
# to 1 s per failure, so the six guesses of the attack in Tests all reach the password check.
mkdir -p /etc/ssh/sshd_config.d
cat > /etc/ssh/sshd_config.d/20-site.conf <<'X'
PasswordAuthentication yes
PerSourcePenalties authfail:1
X
ssh-keygen -A >/dev/null 2>&1
echo '<h1>Example Widgets</h1>' > /var/www/html/index.html 2>/dev/null

mkdir -p /etc/rsyslog.d
cat > /etc/rsyslog.d/60-siem.conf <<'CONF'
auth,authpriv.*  action(type="omfwd" target="192.168.40.10" port="514" protocol="tcp"
                        template="RSYSLOG_TraditionalForwardFormat"
                        queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1")
CONF

# The implant of incident IR-2, as the attacker left it: a renamed copy of curl (nothing harmful exists in
# the lab) and a timer that runs it every 20 seconds.
[ -x /usr/local/sbin/dbus-helper ] || install -m 755 /usr/bin/curl /usr/local/sbin/dbus-helper
cat > /etc/systemd/system/dbus-helper.service <<'UNIT'
[Unit]
Description=D-Bus session helper

[Service]
Type=oneshot
ExecStart=-/usr/local/sbin/dbus-helper -s -m 18 -o /dev/null -A "Mozilla/5.0" http://203.0.113.99:8080/api/v1/poll?id=srv1
UNIT
cat > /etc/systemd/system/dbus-helper.timer <<'UNIT'
[Unit]
Description=D-Bus session helper timer

[Timer]
OnActiveSec=5s
OnUnitActiveSec=20s
AccuracySec=1s

[Install]
WantedBy=timers.target
UNIT
systemctl daemon-reload
systemctl enable --now rsyslog ssh nginx >/dev/null 2>&1
systemctl restart rsyslog
systemctl enable --now dbus-helper.timer >/dev/null 2>&1
true
