# Ticket 1: the report's path no longer depends on the directory the script starts in.
sed -i 's|^out=reports/sites.txt$|out=/srv/reports/sites.txt|' /usr/local/bin/site-report
systemctl start site-report.service
