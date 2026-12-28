# srv1: the office server, with three services the helpdesk has tickets about.
# Every program here is a small lab-made shell script; the unit files are in /etc/systemd/system.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
timeout 60 systemctl is-system-running --wait >/dev/null 2>&1
id invoiced >/dev/null 2>&1 || useradd --system --home-dir /var/lib/invoiced --shell /usr/sbin/nologin invoiced
id queue >/dev/null 2>&1 || useradd --system --home-dir /var/lib/queue --shell /usr/sbin/nologin queue
mkdir -p /var/lib/invoiced /var/lib/queue /var/backups/queue /var/backups/db /var/lib/db
chown invoiced:invoiced /var/lib/invoiced; chown queue:queue /var/lib/queue

# --- invoiced: makes the invoices; reads its settings at start ------------------------------------
mkdir -p /etc/invoiced
cat > /etc/invoiced/invoiced.conf <<'EOF'
# invoiced settings
company="Office Supplies Ltd"
interval=5
EOF
chmod 600 /etc/invoiced/invoiced.conf
cat > /usr/local/bin/invoiced <<'EOF'
#!/bin/bash
# invoiced: read the settings, then write a heartbeat into /var/lib/invoiced/heartbeat every few seconds
conf=/etc/invoiced/invoiced.conf
if ! . "$conf" 2>/dev/null; then
  echo "invoiced: cannot read $conf as user $(id -un): $(cat "$conf" 2>&1 >/dev/null | sed 's/.*: //')" >&2
  exit 1
fi
echo "invoiced: started for $company"
while :; do date +%s > /var/lib/invoiced/heartbeat; sleep "$interval"; done
EOF
cat > /etc/systemd/system/invoiced.service <<'EOF'
[Unit]
Description=Invoice generator
After=network.target

[Service]
Type=exec
User=invoiced
ExecStart=/usr/local/bin/invoiced
Restart=on-failure
RestartSec=1

[Install]
WantedBy=multi-user.target
EOF

# --- queue-worker: works through the order queue all day and night ---------------------------------
cat > /usr/local/bin/queue-worker <<'EOF'
#!/bin/bash
# queue-worker: take one order from the queue every 5 seconds
n=0
while :; do n=$((n + 1)); echo "order $n" > /var/lib/queue/last-order; echo "queue-worker: handled order $n"; sleep 5; done
EOF
cat > /etc/systemd/system/queue-worker.service <<'EOF'
[Unit]
Description=Order queue worker
After=network.target

[Service]
Type=exec
User=queue
ExecStart=/usr/local/bin/queue-worker
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
cat > /usr/local/sbin/queue-snapshot <<'EOF'
#!/bin/bash
# queue-snapshot: copy the order queue into /var/backups/queue
tar -czf /var/backups/queue/queue-$(date +%Y%m%d-%H%M).tar.gz -C /var/lib queue
echo "queue-snapshot: saved the queue"
EOF
cat > /etc/systemd/system/queue-snapshot.service <<'EOF'
[Unit]
Description=Nightly snapshot of the order queue
Conflicts=queue-worker.service
After=queue-worker.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/queue-snapshot
EOF
cat > /etc/systemd/system/queue-snapshot.timer <<'EOF'
[Unit]
Description=Snapshot the order queue every night

[Timer]
OnCalendar=*-*-* 02:30:00
Persistent=true

[Install]
WantedBy=timers.target
EOF

# --- the database backup: should run every night at 01:00 ---------------------------------------
printf 'customers 120\norders 4512\n' > /var/lib/db/office.db
cat > /usr/local/sbin/db-backup <<'EOF'
#!/bin/bash
# db-backup: copy the office database into /var/backups/db
cp /var/lib/db/office.db /var/backups/db/office-$(date +%Y%m%d-%H%M).db
echo "db-backup: copied the database"
EOF
cat > /etc/systemd/system/dbbackup.service <<'EOF'
[Unit]
Description=Back up the office database

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/db-backup
EOF
cat > /etc/systemd/system/db-backup.timer <<'EOF'
[Unit]
Description=Back up the office database every night

[Timer]
OnCalendar=*-*-* 01:00:00
Persistent=true

[Install]
WantedBy=timers.target
EOF
chmod 755 /usr/local/bin/invoiced /usr/local/bin/queue-worker /usr/local/sbin/queue-snapshot /usr/local/sbin/db-backup

# what happened before you arrived: everything was enabled and started, and last night's snapshot ran
systemctl daemon-reload
systemctl enable invoiced.service queue-worker.service queue-snapshot.timer db-backup.timer >/dev/null 2>&1
systemctl start queue-worker.service; sleep 6
systemctl start queue-snapshot.timer queue-snapshot.service
systemctl start invoiced.service db-backup.timer >/dev/null 2>&1
true
