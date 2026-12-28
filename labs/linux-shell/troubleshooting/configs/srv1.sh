# srv1: the office server, a week later. Four users have opened tickets.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
id alice >/dev/null 2>&1 || useradd -m -s /bin/bash alice
id bob >/dev/null 2>&1 || useradd -m -s /bin/bash bob

# tally, the visitor counter, as installed in shell-files
mkdir -p /etc/tally /var/lib/tally /var/log/tally
cat > /usr/local/bin/tally <<'EOT'
#!/bin/sh
# tally: counts visitors. Reads /etc/tally/tally.conf, keeps counts in /var/lib/tally.
echo "tally 1.0: $(wc -l < /var/lib/tally/counts.db) visitors counted"
EOT
chmod 755 /usr/local/bin/tally
printf 'site = office\nlog = /var/log/tally/tally.log\n' > /etc/tally/tally.conf
printf 'visitor 1\nvisitor 2\nvisitor 3\n' > /var/lib/tally/counts.db
# alice tidied her login settings last week
cat >> /home/alice/.profile <<'EOT'

# tidy PATH (alice, Dec 8)
PATH="$HOME/.local/bin:/usr/bin:/bin"
EOT
chown alice:alice /home/alice/.profile

# the daily backups, and bob's script that summarises them
mkdir -p /srv/backup/.partial
for d in 07 08 09 10 11 12 13; do head -c 40960 /dev/zero > "/srv/backup/office-2026-12-$d.tar"; done
head -c 20971520 /dev/zero > /srv/backup/.partial/office-2026-12-09.tar.part
printf '#!/bin/sh\r\n# backup-report: how many backups there are and how much space they use\r\necho "backups: $(ls /srv/backup/*.tar | wc -l)"\r\necho "space used: $(du -sh /srv/backup | cut -f1)"\r\n' > /usr/local/bin/backup-report
chmod 755 /usr/local/bin/backup-report

# the site checker the web team runs every morning as: sitecheck > /srv/reports/sites.txt
mkdir -p /srv/reports
cat > /usr/local/bin/sitecheck <<'EOT'
#!/bin/bash
# sitecheck: one line per web site, ok or the problem
for site in shop blog wiki; do
  if [ -f "/srv/sites/$site/site.conf" ]; then
    echo "$site: ok" >&2
  else
    echo "$site: no site.conf" >&2
  fi
done
EOT
chmod 755 /usr/local/bin/sitecheck
for s in shop blog wiki; do mkdir -p "/srv/sites/$s"; printf 'server_name %s.example.net;\n' "$s" > "/srv/sites/$s/site.conf"; done
: > /srv/reports/sites.txt
true
