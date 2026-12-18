# srv1: the office server. The admin scripts written over the last month, and four tickets about them.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
for u in alice bob carol; do id "$u" >/dev/null 2>&1 || useradd -m -s /bin/bash "$u"; done

# --- site-report: the morning list of web sites, run by a systemd timer at 06:00
mkdir -p /etc/site-report /srv/reports
printf 'shop.example.net\nblog.example.net\nwiki.example.net\n' > /etc/site-report/sites
cat > /usr/local/bin/site-report <<'EOT'
#!/bin/bash
# site-report: writes the morning list of the office web sites.
set -eu
out=reports/sites.txt
{
  echo "Site report for $(date +%F)"
  while read -r site; do
    echo "$site: listed"
  done < /etc/site-report/sites
} > "$out"
echo "site-report: wrote $(wc -l < "$out") lines"
EOT
cat > /etc/systemd/system/site-report.service <<'EOT'
[Unit]
Description=Morning web site report

[Service]
Type=oneshot
ExecStart=/usr/local/bin/site-report
EOT
cat > /etc/systemd/system/site-report.timer <<'EOT'
[Unit]
Description=Run the web site report every morning

[Timer]
OnCalendar=*-*-* 06:00:00

[Install]
WantedBy=timers.target
EOT

# --- archive-old: moves reports older than 30 days out of /srv/reports/old
mkdir -p /srv/reports/old /srv/archive
for f in "january.txt" "february.txt" "Q4 summary.txt" "board minutes.txt" "march.txt"; do
  printf 'report: %s\n' "$f" > "/srv/reports/old/$f"
  touch -d '45 days ago' "/srv/reports/old/$f"
done
printf 'report: this week\n' > /srv/reports/old/this-week.txt
cat > /usr/local/bin/archive-old <<'EOT'
#!/bin/bash
# archive-old [SRC] [DEST]: moves files older than 30 days from SRC (/srv/reports/old) into DEST (/srv/archive).
src=${1:-/srv/reports/old}
dest=${2:-/srv/archive}
for f in $(find "$src" -type f -mtime +30); do
  mv $f "$dest"/
  echo "archived: $(basename "$f")"
done
EOT

# --- quota-report: home folders over the office limit
head -c 3145728 /dev/urandom > /home/alice/photos.tar
head -c 5242880 /dev/urandom > /home/carol/video.mp4
head -c 102400 /dev/urandom > /home/bob/notes.tar
chown alice: /home/alice/photos.tar; chown carol: /home/carol/video.mp4; chown bob: /home/bob/notes.tar
cat > /usr/local/bin/quota-report <<'EOT'
#!/bin/bash
# quota-report: lists the home folders over the office limit of 2 MiB, then how many there are.
limit_kb=2048
count=0
du -sk /home/* | while read -r kb dir; do
  if [ "$kb" -gt "$limit_kb" ]; then
    echo "over: $dir ($kb KiB)"
    count=$((count + 1))
  fi
done
echo "$count users over quota"
EOT

# --- health-check: the morning summary, one line per area
mkdir -p /var/log/office /srv/backup
for d in 10 11 12 13 14; do : > "/srv/backup/office-2026-12-$d.tar"; done
cat > /var/log/office/app.log <<'EOT'
2026-12-15 06:00:01 INFO app started
2026-12-15 06:00:02 INFO 3 sites loaded
2026-12-15 07:12:40 WARN slow answer from blog.example.net (2.1 s)
2026-12-15 08:00:00 INFO hourly save done
EOT
cat > /usr/local/bin/health-check <<'EOT'
#!/bin/bash
# health-check: the morning summary of srv1, one line per area.
set -euo pipefail
echo "disk: $(df --output=pcent / | tail -1 | tr -d ' ') of / used"
echo "home folders: $(ls /home | wc -l)"
errors=$(grep -c ERROR /var/log/office/app.log)
echo "app errors today: $errors"
echo "backups: $(ls /srv/backup | wc -l) files"
echo "done"
EOT

chmod 755 /usr/local/bin/site-report /usr/local/bin/archive-old /usr/local/bin/quota-report /usr/local/bin/health-check
systemctl daemon-reload
systemctl enable --now site-report.timer >/dev/null 2>&1
# the timer's run this morning, as the journal recorded it
systemctl start site-report.service >/dev/null 2>&1
true
