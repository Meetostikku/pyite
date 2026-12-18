# srv1: the office server. The people, groups, folders and files the four labs of this series work on.
mkdir -p /root/answers
for u in "alice:Alice Ng" "bob:Bob Okafor" "carol:Carol Diaz" "dave:Dave Lin"; do
  n=${u%%:*}; id "$n" >/dev/null 2>&1 || useradd -m -s /bin/bash -c "${u#*:}" "$n"
done
printf 'alice:Alice-2026\nbob:Bob-2026\ncarol:Carol-2026\ndave:Dave-2026\n' | chpasswd
for g in finance alpha; do getent group $g >/dev/null || groupadd $g; done
usermod -aG finance alice; usermod -aG finance carol
usermod -aG alpha bob; usermod -aG alpha carol

# lab 1 (modes): the reports tree, with one file anyone may change; a project folder; a file whose owner can't read it
mkdir -p /srv/reports/2025 /srv/alpha /srv/notes
printf 'Sales summary 2025: up 4%%\n' > /srv/reports/summary.txt
printf 'Q1 sales: 1200\n' > /srv/reports/2025/q1.txt
printf 'Q2 sales: 1350\n' > /srv/reports/2025/q2.txt
printf 'Forecast 2026: 5400\n' > /srv/reports/forecast.ods
chown -R alice:alice /srv/reports
chmod 755 /srv/reports /srv/reports/2025
chmod 666 /srv/reports/summary.txt
chmod 600 /srv/reports/2025/q1.txt /srv/reports/2025/q2.txt
chmod 664 /srv/reports/forecast.ods
# lab 3 (acls): bob, who isn't in finance, may edit the forecast
setfacl -m u:bob:rw /srv/reports/forecast.ods
printf 'plan for the alpha launch\n' > /srv/notes/plan.txt
chown bob:alpha /srv/notes/plan.txt
chmod 074 /srv/notes/plan.txt
chmod 755 /srv/alpha

# lab 2 (umask-special): the finance folder, a drop box anyone may write to, a program with the setuid bit
mkdir -p /srv/finance /srv/drop
chown root:finance /srv/finance
chmod 770 /srv/finance
printf 'Budget 2026\nrent,24000\nstaff,310000\n' > /srv/finance/budget.ods
chown alice:finance /srv/finance/budget.ods
chmod 660 /srv/finance/budget.ods
chmod 777 /srv/drop
printf 'notes from the supplier call\n' > /srv/drop/alice-notes.txt
chown alice:alice /srv/drop/alice-notes.txt
chmod 644 /srv/drop/alice-notes.txt
cp /usr/bin/find /usr/local/bin/netcheck
chmod 4755 /usr/local/bin/netcheck
true
