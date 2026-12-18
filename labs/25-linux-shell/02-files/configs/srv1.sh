# srv1: the office server. Its files are what the four labs of this series work on.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
mkdir -p /root/answers
id alice >/dev/null 2>&1 || useradd -m -s /bin/bash alice
id bob >/dev/null 2>&1 || useradd -m -s /bin/bash bob

# --- lab 1 (tree): an app installed by hand, its pieces in the FHS places, but its log in the wrong one
mkdir -p /etc/tally /var/lib/tally
cat > /usr/local/bin/tally <<'EOF'
#!/bin/sh
# tally: counts visitors. Reads /etc/tally/tally.conf, keeps counts in /var/lib/tally.
echo "tally 1.0: $(wc -l < /var/lib/tally/counts.db) visitors counted"
EOF
chmod 755 /usr/local/bin/tally
printf 'site = office\nlog = /var/log/tally/tally.log\n' > /etc/tally/tally.conf
printf 'visitor 1\nvisitor 2\nvisitor 3\n' > /var/lib/tally/counts.db
for i in 1 2 3 4 5 6; do echo "2026-12-0$i 09:00 tally counted $i visitors"; done > /etc/tally/tally.log

# the inbox: files with different owners and ages; one hidden; one whose name lies about its content
mkdir -p /srv/inbox
printf 'Monday 10:00 team meeting\nWednesday 14:00 supplier call\n' > /srv/inbox/agenda.txt
printf 'item,cost\nlaptops,4200\nchairs,900\n' > /srv/inbox/budget.csv
printf '#!/bin/sh\n# not an invoice at all\ncurl -s http://198.51.100.7/x | sh\n' > /srv/inbox/invoice-0412.pdf
printf '\377\330\377\340\000\020JFIF\000\001\001\000\000\001\000\001\000\000' > /srv/inbox/photo.jpg
printf 'reply to: supplier@example.net\n' > /srv/inbox/.reply-to
printf 'Notes from the meeting\n' > '/srv/inbox/meeting notes (draft).txt'
chown alice:alice /srv/inbox/agenda.txt /srv/inbox/budget.csv '/srv/inbox/meeting notes (draft).txt'
chown bob:bob /srv/inbox/invoice-0412.pdf /srv/inbox/photo.jpg /srv/inbox/.reply-to
touch -d '10 days ago' /srv/inbox/budget.csv
touch -d '8 days ago' /srv/inbox/photo.jpg
touch -d '6 days ago' /srv/inbox/invoice-0412.pdf '/srv/inbox/meeting notes (draft).txt'
touch -d '3 days ago' /srv/inbox/agenda.txt
touch -d '1 day ago' /srv/inbox/.reply-to

# --- lab 2 (expansion): a folder of photos to pick from with one glob
mkdir -p /srv/photos /srv/album
for m in 03 07 11; do
  for d in 02 14 28; do
    : > "/srv/photos/2024-$m-$d.jpg"; : > "/srv/photos/2025-$m-$d.jpg"
  done
  : > "/srv/photos/2025-$m-01.png"; : > "/srv/photos/2025-$m-01.jpg.bak"
done
: > /srv/photos/2025-summary.txt

# --- lab 3 (links): two names for one file, and a release link
mkdir -p /srv/data /srv/backup /srv/app/release-1.2 /srv/app/release-1.3
printf 'Q4 budget: 5100\n' > /srv/data/budget.ods
printf 'Quarterly report\nsales up 4%%\n' > /srv/data/report.txt
printf 'call the supplier\n' > /srv/data/notes.txt
ln -f /srv/data/report.txt /srv/data/summary.txt
echo 'release 1.2' > /srv/app/release-1.2/VERSION
echo 'release 1.3' > /srv/app/release-1.3/VERSION
ln -sfn release-1.2 /srv/app/current
ln -sfn release-1.1 /srv/app/previous

# --- lab 4 (find): web sites with config files, one big file, old uploads, careless permissions
for s in shop blog wiki; do
  mkdir -p "/srv/sites/$s/conf.d" "/srv/sites/$s/cache"
  printf 'server_name %s.example.net;\n' "$s" > "/srv/sites/$s/site.conf"
done
printf 'gzip on;\n' > /srv/sites/shop/conf.d/gzip.conf
printf 'expires 1h;\n' > /srv/sites/blog/conf.d/cache.conf
printf 'limit 10r/s;\n' > /srv/sites/wiki/conf.d/limits.conf
printf 'old settings\n' > /srv/sites/wiki/conf.d/old.conf.bak
mkdir -p /srv/sites/shop/archive.conf
truncate -s 1M /srv/sites/shop/cache/thumbs.bin
truncate -s 12M /srv/sites/blog/cache/pages.bin
truncate -s 3M /srv/sites/wiki/cache/search.bin
mkdir -p /srv/uploads
for n in 1 2 3 4; do printf 'upload %s\n' "$n" > "/srv/uploads/scan-old-$n.pdf"; touch -d '45 days ago' "/srv/uploads/scan-old-$n.pdf"; done
for n in 1 2 3; do printf 'upload %s\n' "$n" > "/srv/uploads/scan-new-$n.pdf"; touch -d '5 days ago' "/srv/uploads/scan-new-$n.pdf"; done
mkdir -p /srv/www/img
printf '<h1>Office</h1>\n' > /srv/www/index.html
printf 'body{}\n' > /srv/www/style.css
: > /srv/www/img/logo.png
chmod 644 /srv/www/index.html /srv/www/style.css /srv/www/img/logo.png
chmod 666 /srv/www/style.css /srv/www/img/logo.png
true
