# srv1: the office server. Everything the three labs of this series look at is set up here: a processor hog
# started by cron, a service that leaks memory, a small log file system that is full, and a program that
# writes to the disk far too often. Every program is a small lab-made script in /usr/local/bin you can cat.
# The VM under the lab is shared, so every hog here is held small: one processor, at most 100 MB of memory,
# a 40 MB file system in memory, and about 256 KB of disk writes a second.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
# wait until systemd has started the container's units, so the systemctl lines below talk to a running manager
timeout 90 systemctl is-system-running --wait >/dev/null 2>&1 || true

# --- lab 1 (cpu-memory) -------------------------------------------------------------------------
# indexer: "rebuilds the search index". It is sha1sum under another name, hashing zeros forever, so it uses
# all of one processor. cron starts it, pinned to processor 0 (taskset), whenever it isn't running.
cp /usr/bin/sha1sum /usr/local/bin/indexer
cat > /etc/cron.d/indexer <<'EOF'
# Rebuild the search index every night (added by the previous administrator).
* * * * * root pgrep -x indexer >/dev/null || taskset -c 0 /usr/local/bin/indexer /dev/zero >/dev/null 2>&1
EOF
chmod 644 /etc/cron.d/indexer
# cachesvc: keeps the shop's price lists in memory. With cache_mb=0 it never forgets one: a leak.
cat > /etc/cachesvc.conf <<'EOF'
# cachesvc settings, read at start
# cache_mb: how many price lists (1 MB each) to keep in memory; 0 keeps every one, with no limit
cache_mb=0
EOF
cat > /usr/local/bin/cachesvc <<'EOF'
#!/bin/bash
# cachesvc: loads a new 1 MB price list every second and keeps the newest cache_mb of them in memory.
. /etc/cachesvc.conf
echo "cachesvc starting: cache_mb=$cache_mb"
lists=()
n=0
while :; do
  slot=$n
  # with a limit, the new list takes the place of the oldest one
  if [ "$cache_mb" -gt 0 ]; then slot=$((n % cache_mb)); fi
  # lab safety: never hold more than 100 lists, so this copy can't hurt the shared VM
  if [ $slot -lt 100 ]; then lists[$slot]=$(head -c 1048576 /dev/zero | tr '\0' p); fi
  n=$((n + 1))
  sleep 1
done
EOF
cat > /etc/systemd/system/cachesvc.service <<'EOF'
[Unit]
Description=Price list cache for the web shop

[Service]
ExecStart=/usr/local/bin/cachesvc
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

# --- lab 2 (disk-space) -------------------------------------------------------------------------
# /var/log/shop: the shop's own small log file system, 40 MB. The container can't make a disk partition, so
# it is a tmpfs (a file system in memory); df, du and lsof treat it like any other.
mkdir -p /var/log/shop
mountpoint -q /var/log/shop || mount -t tmpfs -o size=40m,mode=755 shoplogs /var/log/shop
if [ ! -e /var/log/shop/.prepared ]; then
  touch /var/log/shop/.prepared
  # five archived logs of 1 MB each, one per day
  for d in 1 2 3 4 5; do
    head -c 1048576 /dev/urandom | gzip -1 > /var/log/shop/shop.log.$d.gz
    touch -d "$d days ago" /var/log/shop/shop.log.$d.gz
  done
  # a 12 MB memory dump someone made while chasing a bug last month, and forgot
  mkdir -p /var/log/shop/debug
  head -c 12582912 /dev/urandom > /var/log/shop/debug/shopd-core.dump
  touch -d "30 days ago" /var/log/shop/debug/shopd-core.dump
  # the current log, already 20 MB of orders
  yes "2026-12-14T09:12:31+00:00 order 1042 accepted, 3 items" | head -c 20971520 > /var/log/shop/shop.log
fi
# shopd: the shop's order service. It writes a line per order to standard output, which systemd appends
# to /var/log/shop/shop.log (StandardOutput=append:).
cat > /usr/local/bin/shopd <<'EOF'
#!/bin/bash
# shopd: takes an order every 2 seconds and logs it to standard output
n=1100
while :; do
  n=$((n + 1)); echo "$(date -Iseconds) order $n accepted, 2 items"
  sleep 2
done
EOF
cat > /etc/systemd/system/shopd.service <<'EOF'
[Unit]
Description=Web shop order service

[Service]
ExecStart=/usr/local/bin/shopd
StandardOutput=append:/var/log/shop/shop.log
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF

# --- lab 3 (io) ---------------------------------------------------------------------------------
# reportd: rebuilds the sales report, forcing every 4 KB to disk (fsync). Someone set interval=0.5 while
# testing, so it rebuilds twice a second instead of every five minutes.
cat > /etc/reportd.conf <<'EOF'
# reportd settings, read at start
# interval: seconds between rebuilds of /var/lib/reports/sales.txt (vendor default 300)
interval=0.5
EOF
cat > /usr/local/bin/reportd <<'EOF'
#!/usr/bin/python3
# reportd: rebuilds /var/lib/reports/sales.txt every <interval> seconds. It writes the report 4 KB at a
# time and forces each piece to the disk with fsync, then renames the new copy over the old one.
import os, time
conf = {}
for line in open("/etc/reportd.conf"):
    if "=" in line and not line.startswith("#"):
        key, value = line.strip().split("=", 1)
        conf[key] = value
interval = float(conf.get("interval", "300"))
print(f"reportd starting: interval={conf.get('interval', '300')}", flush=True)
os.makedirs("/var/lib/reports", exist_ok=True)
while True:
    with open("/var/lib/reports/sales.tmp", "wb") as f:
        for i in range(32):
            f.write(b"x" * 4095 + b"\n")
            os.fsync(f.fileno())
    os.replace("/var/lib/reports/sales.tmp", "/var/lib/reports/sales.txt")
    time.sleep(interval)
EOF
cat > /etc/systemd/system/reportd.service <<'EOF'
[Unit]
Description=Sales report builder

[Service]
ExecStart=/usr/local/bin/reportd

[Install]
WantedBy=multi-user.target
EOF

chmod 755 /usr/local/bin/cachesvc /usr/local/bin/shopd /usr/local/bin/reportd
systemctl daemon-reload
systemctl enable --now cachesvc.service shopd.service reportd.service >/dev/null 2>&1
# someone "freed space" by deleting the current log; shopd still has it open
sleep 1
rm -f /var/log/shop/shop.log
true
