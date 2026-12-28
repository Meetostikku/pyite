# srv1: the company's public web server in the DMZ (Debian 13, systemd). It runs nginx and SSH, and sends
# every log line to siem over TCP 514. Two accounts matter in this series:
#   deploy   the build pipeline's account: a guessable password and sudo without a password (the weakness)
#   analyst  the security team's account: siem's key only, for live response
# The intrusion itself is not planted here: mallory's start script really guesses deploy's password over
# SSH and installs its persistence, so the journal holds the real events, at the times they happened.
ip link set eth1 mtu 1500
ip addr add 192.168.20.10/24 dev eth1 2>/dev/null
ip route replace default via 192.168.20.1

id deploy >/dev/null 2>&1 || useradd -m -s /bin/bash -c "build pipeline" deploy
echo 'deploy:deploy2026' | chpasswd
echo 'deploy ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/90-deploy
chmod 440 /etc/sudoers.d/90-deploy

id analyst >/dev/null 2>&1 || useradd -m -s /bin/bash -c "security operations" analyst
mkdir -p /home/analyst/.ssh
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEloug79ktukLmEpqm2ZsGS5wfGBPDXLXAADoL+VzDhL analyst@siem (lab test key)' > /home/analyst/.ssh/authorized_keys
chown -R analyst:analyst /home/analyst/.ssh && chmod 700 /home/analyst/.ssh && chmod 600 /home/analyst/.ssh/authorized_keys
echo 'analyst ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/80-soc
chmod 440 /etc/sudoers.d/80-soc

# The web site
mkdir -p /var/www/html
echo 'srv1: parcel tracking (lab web site)' > /var/www/html/index.html
cat > /etc/nginx/sites-available/default <<'NGX'
server { listen 80 default_server; root /var/www/html; index index.html; }
NGX

# Every log line to siem, the security team's log store, over TCP 514. The queue keeps up to 10000 lines in
# memory while siem can't be reached.
cat > /etc/rsyslog.d/90-siem.conf <<'CONF'
*.* action(type="omfwd" target="192.168.40.10" port="514" protocol="tcp"
           queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1")
CONF
systemctl enable --now rsyslog ssh nginx >/dev/null 2>&1
true
