# srv1: the office web server, with three tickets open against it.
# Every program and schedule here was made for the PYITE lab: small shell scripts in /usr/local.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
timeout 60 systemctl is-system-running --wait >/dev/null 2>&1

# --- the web app: keeps uploads and its log on its own small file system (20 MB, in memory) --------
mkdir -p /srv/webapp
mountpoint -q /srv/webapp || mount -t tmpfs -o size=20m,mode=755 webapp /srv/webapp
mkdir -p /srv/webapp/uploads /srv/webapp/logs /etc/webapp
cat > /etc/webapp/webapp.conf <<'EOF'
# webapp settings (webapp is a stand-in web app made for the PYITE lab)
uploads=/srv/webapp/uploads
log=/srv/webapp/logs/webapp.log
debug=yes
EOF
cat > /usr/local/bin/webapp <<'EOF'
#!/bin/bash
# webapp: a stand-in web app made for the PYITE lab. It pretends to handle a request every second
# and writes a line about each one to its log file. Settings: /etc/webapp/webapp.conf.
. /etc/webapp/webapp.conf
exec 3>>"$log"
echo "webapp: started; uploads go to $uploads, the log to $log"
pad=$(printf '%0400d' 0 | tr 0 .)
n=0
while :; do
  n=$((n + 1))
  { echo "$(date -Is) request $n handled"
    if [ "$debug" = yes ]; then
      for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do echo "$(date -Is) DEBUG request $n part $i $pad"; done
    fi; } >&3 2>/dev/null
  sleep 1
done
EOF
cat > /etc/systemd/system/webapp.service <<'EOF'
[Unit]
Description=The office web app (a stand-in made for the PYITE lab)
After=network.target

[Service]
Type=exec
ExecStart=/usr/local/bin/webapp
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF

# --- a job that refreshes the reports cache ----------------------------------------------------------
cat > /usr/local/sbin/report-cache <<'EOF'
#!/bin/bash
# report-cache: made for the PYITE lab. Pretends to rebuild the reports cache: it keeps one
# processor busy for 40 seconds (only CPU 3, so it never slows the other labs down), then exits.
taskset -cp 3 $$ >/dev/null 2>&1
end=$((SECONDS + 40))
while [ "$SECONDS" -lt "$end" ]; do :; done
EOF
cat > /etc/cron.d/report-cache <<'EOF'
# Rebuild the reports cache (a job made for the PYITE lab)
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
* * * * * root /usr/local/sbin/report-cache
EOF
chmod 644 /etc/cron.d/report-cache

# --- logs: rsyslog writes /var/log/syslog and sends every message to the log server ws1 -----------
cat > /usr/local/bin/heartbeat <<'EOF'
#!/bin/bash
# heartbeat: made for the PYITE lab. Logs one line every 10 seconds, so the log server can see srv1 is alive.
while :; do logger -t heartbeat -p user.info "srv1 is alive (a heartbeat made for the PYITE lab)"; sleep 10; done
EOF
cat > /etc/systemd/system/heartbeat.service <<'EOF'
[Unit]
Description=Log a heartbeat every 10 seconds (made for the PYITE lab)

[Service]
Type=exec
ExecStart=/usr/local/bin/heartbeat

[Install]
WantedBy=multi-user.target
EOF
cat > /etc/rsyslog.d/90-forward.conf <<'EOF'
# Send every message to the log server, ws1, as well
*.* @@192.168.1.20:514
EOF
chmod 755 /usr/local/bin/webapp /usr/local/sbin/report-cache /usr/local/bin/heartbeat

systemctl daemon-reload
systemctl enable --now rsyslog.service >/dev/null 2>&1
systemctl enable --now webapp.service heartbeat.service >/dev/null 2>&1
systemctl restart cron.service

# what happened before you arrived: weeks of log lines, then someone deleted the log to make room
sleep 2
yes "$(date -Is) DEBUG request 0 part 0 $(printf '%0400d' 0 | tr 0 .)" | head -c 19400000 >> /srv/webapp/logs/webapp.log
rm -f /srv/webapp/logs/webapp.log
true
