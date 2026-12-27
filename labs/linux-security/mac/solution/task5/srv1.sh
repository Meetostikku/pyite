# the job now keeps a log: it runs date and creates /var/log/sales-report.log, so the profile allows both
sed -i 's|^LOG=.*|LOG=/var/log/sales-report.log|' /etc/sales-report.conf
f=/etc/apparmor.d/usr.local.bin.sales-report
grep -q '^  /usr/bin/date ix,' "$f" || sed -i 's|^  /usr/bin/wc ix,|&\n  /usr/bin/date ix,|' "$f"
grep -q '^  /var/log/sales-report.log w,' "$f" || sed -i 's|^  /srv/reports/daily.txt rw,|&\n  /var/log/sales-report.log w,|' "$f"
apparmor_parser -r "$f"
systemctl start sales-report.service
