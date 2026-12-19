# srv1: the site's web server in the DMZ (Debian 13, systemd). nginx serves the website, sshd lets the
# web team in with passwords, and rsyslog writes sshd's messages to /var/log/auth.log. Its clock keeps the
# site's local time (America/Chicago). The account deploy has a weak password: the attack in this series
# guesses it.
ip link set eth1 mtu 1500
ip addr add 192.168.20.10/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace default via 192.168.20.1
ln -sf /usr/share/zoneinfo/America/Chicago /etc/localtime
echo America/Chicago > /etc/timezone

id deploy >/dev/null 2>&1 || useradd -m -s /bin/bash -c "Deploy account, web team" deploy
echo 'deploy:summer2026' | chpasswd
id monitor >/dev/null 2>&1 || useradd -m -s /bin/bash -c "Monitoring checks" monitor
echo 'monitor:rotated-in-november-7' | chpasswd

# Password logins are on. OpenSSH 10 punishes an address that keeps failing (PerSourcePenalties): by
# default 5 s of refusal per failed login, and from 15 s of penalty on the address is refused. This site
# lowered it to 1 s per failure, so a slow guesser (one try a second, as in this series) is never refused.
cat > /etc/ssh/sshd_config.d/20-site.conf <<'X'
PasswordAuthentication yes
PerSourcePenalties authfail:1
X
ssh-keygen -A >/dev/null 2>&1
echo '<h1>Example Widgets</h1>' > /var/www/html/index.html 2>/dev/null
systemctl enable --now rsyslog >/dev/null 2>&1
systemctl enable --now ssh >/dev/null 2>&1
systemctl enable --now nginx >/dev/null 2>&1
mkdir -p /etc/rsyslog.d
true
