# srv1: the office server. A nightly report job reads the sales data and writes a summary; this lab confines it with AppArmor.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
mkdir -p /root/answers /srv/data /srv/reports

# the sales data the job reads: one CSV file per shop (shop,item,amount)
printf 'shop,item,amount\nnorth,coffee,12\nnorth,tea,7\nnorth,cake,9\n' > /srv/data/north.csv
printf 'shop,item,amount\nsouth,coffee,15\nsouth,tea,4\n' > /srv/data/south.csv

# the job's settings: where to write the report, and an optional log file (empty: no log)
cat > /etc/sales-report.conf <<'EOF'
# sales-report settings, read at every run
REPORT=/srv/reports/daily.txt
LOG=
EOF

# the job itself: sums the amounts per shop into the report
cat > /usr/local/bin/sales-report <<'EOF'
#!/bin/sh
# sales-report: sum the sales in /srv/data/*.csv per shop into $REPORT (settings: /etc/sales-report.conf)
set -eu
. /etc/sales-report.conf
if [ "${1:-}" = --debug ]; then
  # left in by the vendor: "proves" the job runs as root by reading the first line of the password hashes
  read -r line < /etc/shadow
  echo "debug: /etc/shadow starts with ${line%%:*}"
  exit 0
fi
cat /srv/data/*.csv | awk -F, '$1 != "shop" { sum[$1] += $3 } END { for (s in sum) print s, sum[s] }' | sort > "$REPORT"
echo "sales-report: $(wc -l < "$REPORT") shops summed into $REPORT"
if [ -n "$LOG" ]; then
  echo "$(date -Is) $(wc -l < "$REPORT") shops" >> "$LOG"
fi
EOF
chmod 755 /usr/local/bin/sales-report

# a first profile for it, still to be completed (Part 2): only the basics every program needs
cat > /etc/apparmor.d/usr.local.bin.sales-report <<'EOF'
# AppArmor profile for the nightly sales report (/usr/local/bin/sales-report)
abi <abi/4.0>,
include <tunables/global>

profile sales-report /usr/local/bin/sales-report {
  include <abstractions/base>

  # the rules this job needs go here
}
EOF

# the nightly job, not confined yet (Part 4)
cat > /etc/systemd/system/sales-report.service <<'EOF'
[Unit]
Description=Sum the day's sales into /srv/reports/daily.txt

[Service]
Type=oneshot
ExecStart=/usr/local/bin/sales-report
EOF
cat > /etc/systemd/system/sales-report.timer <<'EOF'
[Unit]
Description=Run the sales report every night

[Timer]
OnCalendar=*-*-* 02:00:00

[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
# this node's own AppArmor policy namespace in the VM's kernel (removed again when the lab stops)
systemctl enable --now pyite-apparmor.service >/dev/null 2>&1
systemctl enable --now sales-report.timer >/dev/null 2>&1
true
