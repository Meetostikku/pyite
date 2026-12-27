# srv1: the office server. The services the four labs of this series read the logs of are set up here.
# Each one is a small lab-made program, run as a systemd service so its output goes to the journal.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
mkdir -p /root/answers
cd /

# systemctl only works once systemd has finished starting the container.
timeout 60 systemctl is-system-running --wait >/dev/null 2>&1

# --- lab 2 (persistent), part 1 -------------------------------------------------------------------
# Some old archived journal files on disk, made while the journal was still persistent: four rotations.
mid=$(cat /etc/machine-id)
if ! ls /var/log/journal/"$mid"/system@*.journal >/dev/null 2>&1; then
  # Make sure journald writes to /var/log/journal, not /run, first (it moves there once flushed).
  for t in $(seq 30); do
    journalctl --flush >/dev/null 2>&1
    [ -e /var/log/journal/"$mid"/system.journal ] && break
    sleep 1
  done
  for i in 1 2 3 4; do
    logger -t installer "lab setup: test entry $i, made for the lab"
    journalctl --rotate >/dev/null 2>&1
  done
fi
# The previous administrator kept the journal in memory only.
mkdir -p /etc/systemd/journald.conf.d
cat > /etc/systemd/journald.conf.d/50-memory.conf <<'EOF'
# Saves disk writes. -- the previous administrator
[Journal]
Storage=volatile
EOF
systemctl restart systemd-journald

# --- lab 1 (journalctl) ---------------------------------------------------------------------------
# ledger: posts batches of payments and logs one line per batch. One batch is rejected; that line
# starts with <3>, which journald reads as priority 3 (err), see SyslogLevelPrefix= in systemd.exec(5).
cat > /usr/local/bin/ledger <<'EOF'
#!/bin/bash
# ledger: made for the lab. Logs a line per batch to standard output, which systemd sends to the journal.
n=4460
while true; do
  n=$((n + 1))
  if [ "$n" = 4471 ]; then
    echo "<3>batch $n rejected: checksum mismatch, nothing was posted"
  else
    echo "batch $n posted"
  fi
  [ "$n" -gt 4480 ] && n=4460
  sleep 2
done
EOF
# mailer: sends the office's mail. It also logs an error, so priority alone doesn't find ledger's.
cat > /usr/local/bin/mailer <<'EOF'
#!/bin/bash
# mailer: made for the lab.
while true; do
  echo "queue run: 0 messages waiting"
  echo "<3>relay mail.example.net refused the connection, will retry"
  sleep 20
done
EOF
chmod +x /usr/local/bin/ledger /usr/local/bin/mailer
for s in ledger mailer; do
  cat > /etc/systemd/system/$s.service <<EOF
[Unit]
Description=$s (made for the lab)

[Service]
ExecStart=/usr/local/bin/$s

[Install]
WantedBy=multi-user.target
EOF
done
systemctl daemon-reload
systemctl enable --now ledger.service mailer.service >/dev/null 2>&1

# monitor: one to two minutes after the start (a random delay, 60-119 s), a lab-made monitor reports a 30-second
# window, ended 20 seconds earlier, in which payments were slow (journalctl lab, Task 2). ledger's batch numbers
# repeat every 42 seconds, so the random delay decides which of them fall in the window.
cat > /usr/local/bin/monitor-report <<'EOF'
#!/bin/sh
# monitor-report: made for the lab. Logs one warning naming a time window that has just passed.
now=$(date +%s)
from=$(date -d "@$((now - 50))" '+%Y-%m-%d %H:%M:%S')
to=$(date -d "@$((now - 20))" '+%Y-%m-%d %H:%M:%S')
logger -t monitor -p user.warning "payments were slow from $from to $to"
EOF
chmod +x /usr/local/bin/monitor-report
if ! journalctl -q -t monitor -n1 | grep -q .; then
  systemd-run --quiet --on-active=$((60 + $(od -An -N1 -tu1 /dev/urandom) % 60)) --unit=monitor-report /usr/local/bin/monitor-report >/dev/null 2>&1 || true
fi

# refunds: entries written straight to the journal with an extra field, CUSTOMER.
if ! journalctl -q -t refunds -n1 | grep -q .; then
  for c in C-1043 C-2291 C-3310 C-2291 C-1043 C-2291 C-5012; do
    printf 'MESSAGE=refund issued\nCUSTOMER=%s\nSYSLOG_IDENTIFIER=refunds\nPRIORITY=5\n' "$c" | logger --journald
  done
fi

# --- lab 3 (syslog) -------------------------------------------------------------------------------
# billing: sends a line to syslog facility local3 every 10 seconds, the way many older programs log.
cat > /usr/local/bin/billing <<'EOF'
#!/bin/bash
# billing: made for the lab. Logs through syslog(3) with logger, facility local3.
n=880
while true; do
  n=$((n + 1))
  logger -p local3.info -t billing "invoice $n sent"
  sleep 10
done
EOF
chmod +x /usr/local/bin/billing
cat > /etc/systemd/system/billing.service <<'EOF'
[Unit]
Description=billing (made for the lab)

[Service]
ExecStart=/usr/local/bin/billing

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now billing.service >/dev/null 2>&1

# --- lab 4 (rotation) -----------------------------------------------------------------------------
# orders: writes a line a second to its own log file, which it opens once at start. On SIGHUP it
# closes the file and opens it again by name.
mkdir -p /var/log/orders
cat > /usr/local/bin/orders <<'EOF'
#!/bin/bash
# orders: made for the lab. Keeps /var/log/orders/orders.log open; SIGHUP reopens it.
log=/var/log/orders/orders.log
exec 3>>"$log"
trap 'exec 3>&-; exec 3>>"$log"; echo "$(date +%T) orders[$$]: reopened $log" >&3' HUP
n=0
while true; do
  n=$((n + 1))
  echo "$(date +%T) orders[$$]: order $n received, $(head -c 48 /dev/urandom | base64 -w0)" >&3
  sleep 1 & wait $!
done
EOF
chmod +x /usr/local/bin/orders
cat > /etc/systemd/system/orders.service <<'EOF'
[Unit]
Description=orders (made for the lab)

[Service]
ExecStart=/usr/local/bin/orders

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now orders.service >/dev/null 2>&1
true
