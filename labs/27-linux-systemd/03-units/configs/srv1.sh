# srv1: the office server. The image installs nginx stopped and disabled; cron and atd are enabled and running.
# Everything below that isn't from a Debian package is made for this series, and says so.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
# wait until systemd has started the container's units, so the systemctl lines below talk to a running manager
timeout 90 systemctl is-system-running --wait >/dev/null 2>&1 || true

# --- lab 1 (services): a page for nginx to serve, and a leftover service nobody needs
printf '<h1>srv1: the office intranet</h1>\n' > /var/www/html/index.html
cat > /usr/local/bin/legacy-sync <<'SCRIPT'
#!/bin/sh
# legacy-sync: made for this lab. It stands in for the agent of a file-sync product the office stopped using:
# it listens on TCP port 8730 and does nothing else.
echo "legacy-sync: listening on port 8730"
exec nc -lk 8730
SCRIPT
chmod 755 /usr/local/bin/legacy-sync
# in /usr/local/lib/systemd/system, where units installed by hand (not by a package) go; /etc/systemd/system stays the admin's
mkdir -p /usr/local/lib/systemd/system
cat > /usr/local/lib/systemd/system/legacy-sync.service <<'UNIT'
[Unit]
Description=Legacy file sync agent (made for this lab)

[Service]
ExecStart=/usr/local/bin/legacy-sync

[Install]
WantedBy=multi-user.target
UNIT

# --- lab 2 (unit files): a small daemon with no unit file yet, and the system user it should run as
id statuspage >/dev/null 2>&1 || useradd --system --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin statuspage
cat > /usr/local/bin/statuspage <<'SCRIPT'
#!/bin/sh
# statuspage: made for this lab. Every 5 seconds it rewrites /var/www/html/status.txt, a page nginx serves.
n=0
while true; do
  n=$((n + 1))
  printf 'srv1 status page\nupdate %s at %s\nwritten by user %s, process %s\n' \
    "$n" "$(date +%H:%M:%S)" "$(id -un)" "$$" > /var/www/html/status.txt
  sleep 5
done
SCRIPT
chmod 755 /usr/local/bin/statuspage
touch /var/www/html/status.txt
chown statuspage:statuspage /var/www/html/status.txt

# --- lab 5 (resources): a processor-hungry job to hold to a limit
mkdir -p /var/lib/report
cat > /usr/local/bin/report <<'SCRIPT'
#!/bin/sh
# report: made for this lab. It stands in for a heavy monthly report: 20 seconds of hashing zeros, then a timestamp.
timeout 20 sha1sum /dev/zero
date > /var/lib/report/last-run
SCRIPT
chmod 755 /usr/local/bin/report
cat > /etc/systemd/system/report.service <<'UNIT'
[Unit]
Description=Monthly report builder (made for this lab)

[Service]
Type=oneshot
ExecStart=/usr/local/bin/report
UNIT

systemctl daemon-reload
systemctl enable --now legacy-sync.service >/dev/null 2>&1
true
