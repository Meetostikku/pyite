# srv1: the office server. The text on it is what the four labs of this series read, cut and edit.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
mkdir -p /root/answers

# --- lab 1 (streams): a nightly job that writes to stdout and stderr, its log, a list of logs to compress
cat > /usr/local/bin/nightly <<'EOF'
#!/bin/sh
# nightly: writes the office's nightly reports. Progress goes to stdout, problems to stderr.
echo "nightly: report sales.csv written"
echo "nightly: warning: /srv/share/scans is not readable, skipped" >&2
echo "nightly: report staff.csv written"
echo "nightly: error: mail server did not answer, reports not sent" >&2
echo "nightly: done, 2 reports"
EOF
chmod 755 /usr/local/bin/nightly
mkdir -p /var/log/nightly
printf '%s\n' "nightly: report sales.csv written" "nightly: report staff.csv written" "nightly: done, 2 reports" \
  "nightly: report sales.csv written" "nightly: report staff.csv written" "nightly: done, 2 reports" > /var/log/nightly/nightly.log
mkdir -p /srv/archive
for f in web-2026-11.log mail-2026-11.log 'old app.log' web-2026-12.log; do
  printf 'archived log lines of %s\n' "$f" > "/srv/archive/$f"
done
printf '%s\n' /srv/archive/web-2026-11.log /srv/archive/mail-2026-11.log '/srv/archive/old app.log' > /srv/archive/compress.list

# --- labs 2 and 3 (regex, filters): logs copied from the shop's web server, web1, for analysis
mkdir -p /srv/logs
cat > /srv/logs/access.log <<'EOF'
198.51.100.23 - - [14/Dec/2026:09:00:02 +0000] "GET / HTTP/1.1" 200 5120 "-" "Mozilla/5.0"
198.51.100.23 - - [14/Dec/2026:09:00:03 +0000] "GET /style.css HTTP/1.1" 200 1830 "https://shop.example.net/" "Mozilla/5.0"
198.51.100.23 - - [14/Dec/2026:09:00:03 +0000] "GET /logo.png HTTP/1.1" 200 14045 "https://shop.example.net/" "Mozilla/5.0"
192.0.2.44 - - [14/Dec/2026:09:01:10 +0000] "GET /promo/404-sale HTTP/1.1" 200 3310 "-" "Mozilla/5.0"
192.0.2.44 - - [14/Dec/2026:09:01:12 +0000] "GET /cart HTTP/1.1" 200 2210 "https://shop.example.net/promo/404-sale" "Mozilla/5.0"
192.0.2.44 - - [14/Dec/2026:09:01:30 +0000] "POST /cart/add HTTP/1.1" 302 0 "https://shop.example.net/cart" "Mozilla/5.0"
203.0.113.9 - - [14/Dec/2026:09:02:01 +0000] "GET /wp-login.php HTTP/1.1" 404 512 "-" "curl/8.5.0"
203.0.113.9 - - [14/Dec/2026:09:02:01 +0000] "GET /.env HTTP/1.1" 404 512 "-" "curl/8.5.0"
203.0.113.9 - - [14/Dec/2026:09:02:02 +0000] "GET /admin HTTP/1.1" 404 512 "-" "curl/8.5.0"
203.0.113.9 - - [14/Dec/2026:09:02:02 +0000] "GET /backup.zip HTTP/1.1" 404 512 "-" "curl/8.5.0"
203.0.113.9 - - [14/Dec/2026:09:02:03 +0000] "GET /phpmyadmin/ HTTP/1.1" 404 512 "-" "curl/8.5.0"
203.0.113.9 - - [14/Dec/2026:09:02:03 +0000] "GET /.git/config HTTP/1.1" 404 512 "-" "curl/8.5.0"
198.51.100.23 - - [14/Dec/2026:09:05:40 +0000] "GET /products HTTP/1.1" 200 8820 "https://shop.example.net/" "Mozilla/5.0"
198.51.100.23 - - [14/Dec/2026:09:05:41 +0000] "GET /products/chair-404 HTTP/1.1" 200 4100 "https://shop.example.net/products" "Mozilla/5.0"
198.51.100.23 - - [14/Dec/2026:09:06:15 +0000] "GET /products/desk-12 HTTP/1.1" 200 4250 "https://shop.example.net/products" "Mozilla/5.0"
198.51.100.77 - - [14/Dec/2026:09:07:00 +0000] "GET / HTTP/1.1" 304 0 "-" "Mozilla/5.0"
198.51.100.77 - - [14/Dec/2026:09:07:02 +0000] "GET /products/lamp-3 HTTP/1.1" 404 512 "https://shop.example.net/" "Mozilla/5.0"
198.51.100.77 - - [14/Dec/2026:09:07:05 +0000] "GET /search?q=lamp HTTP/1.1" 200 2950 "https://shop.example.net/" "Mozilla/5.0"
192.0.2.44 - - [14/Dec/2026:09:08:20 +0000] "GET /checkout HTTP/1.1" 500 640 "https://shop.example.net/cart" "Mozilla/5.0"
192.0.2.44 - - [14/Dec/2026:09:08:31 +0000] "GET /checkout HTTP/1.1" 200 3900 "https://shop.example.net/cart" "Mozilla/5.0"
198.51.100.23 - - [14/Dec/2026:09:10:12 +0000] "GET /cart HTTP/1.1" 200 2210 "https://shop.example.net/products/desk-12" "Mozilla/5.0"
198.51.100.23 - - [14/Dec/2026:09:10:30 +0000] "POST /cart/add HTTP/1.1" 302 0 "https://shop.example.net/cart" "Mozilla/5.0"
198.51.100.23 - - [14/Dec/2026:09:11:02 +0000] "GET /checkout HTTP/1.1" 200 3900 "https://shop.example.net/cart" "Mozilla/5.0"
203.0.113.9 - - [14/Dec/2026:09:12:44 +0000] "GET /old-shop HTTP/1.1" 301 178 "-" "curl/8.5.0"
192.0.2.44 - - [14/Dec/2026:09:14:00 +0000] "GET /help/error-404 HTTP/1.1" 200 1404 "-" "Mozilla/5.0"
EOF
cat > /srv/logs/auth.log <<'EOF'
Dec 14 03:10:01 web1 sshd[2211]: Invalid user admin from 203.0.113.9 port 50122
Dec 14 03:10:03 web1 sshd[2211]: Failed password for invalid user admin from 203.0.113.9 port 50122 ssh2
Dec 14 03:10:09 web1 sshd[2215]: Failed password for root from 203.0.113.9 port 50130 ssh2
Dec 14 03:10:15 web1 sshd[2219]: Invalid user oracle from 203.0.113.9 port 50141
Dec 14 03:10:17 web1 sshd[2219]: Failed password for invalid user oracle from 203.0.113.9 port 50141 ssh2
Dec 14 03:11:40 web1 sshd[2230]: Invalid user test1 from 198.51.100.200 port 41002
Dec 14 03:11:42 web1 sshd[2230]: Failed password for invalid user test1 from 198.51.100.200 port 41002 ssh2
Dec 14 03:11:50 web1 sshd[2234]: Invalid user admin from 198.51.100.200 port 41010
Dec 14 03:11:52 web1 sshd[2234]: Failed password for invalid user admin from 198.51.100.200 port 41010 ssh2
Dec 14 03:12:30 web1 sshd[2240]: Invalid user pi from 203.0.113.9 port 50177
Dec 14 03:12:32 web1 sshd[2240]: Failed password for invalid user pi from 203.0.113.9 port 50177 ssh2
Dec 14 08:58:12 web1 sshd[2301]: Accepted publickey for alice from 192.168.1.20 port 51000 ssh2: ED25519 SHA256:q8Yw2fL0mA3nV7cK1pZr9tXe4bHs6uJd5gWo0iNy2Ek
Dec 14 08:58:12 web1 sshd[2301]: pam_unix(sshd:session): session opened for user alice(uid=1000) by alice(uid=0)
Dec 14 09:30:05 web1 sshd[2301]: pam_unix(sshd:session): session closed for user alice
EOF

# the shop's configuration snippets, one with debug switched on in each of three spellings
mkdir -p /srv/conf/site /srv/conf/workers
printf '# app.conf\ndebug = false\nthreads = 4\n' > /srv/conf/app.conf
printf '# cache.conf\nDebug=True\nsize = 256M\n' > /srv/conf/site/cache.conf
printf '# mail.conf\n# debug = true   (uncomment to trace mail)\nrelay = mail.example.net\n' > /srv/conf/site/mail.conf
printf '# search.conf\ndebug_level = on\nindex = /var/lib/search\n' > /srv/conf/site/search.conf
printf '# queue.conf\n   debug   =   yes\nmax_jobs = 20\n' > /srv/conf/workers/queue.conf
printf '# images.conf\nresize = on\nnodebug = true\n' > /srv/conf/workers/images.conf

# --- lab 3 (filters): the staff list, exported from the old directory with its capitals as typed
mkdir -p /srv/data
cat > /srv/data/staff.csv <<'EOF'
name,department,email,office
Alice Moreau,Sales,Alice.Moreau@Example.NET,Paris
Bob Okafor,IT,bob.okafor@example.net,Lagos
Chen Wei,Sales,Chen.Wei@example.net,Paris
Dana Kowalski,Finance,DANA.KOWALSKI@EXAMPLE.NET,Warsaw
Emil Larsen,IT,emil.larsen@Example.net,Oslo
Fatima Haddad,Support,Fatima.Haddad@example.NET,Paris
EOF

# --- lab 4 (editing): the shop's main configuration file
mkdir -p /etc/shop /var/log/shop
cat > /etc/shop/shop.conf <<'EOF'
# shop.conf: settings for the shop web application
# Restart the shop after a change.

[server]
listen_port = 8080
workers = 2
log_file = /var/log/shop/shop.log

[database]
host = db-old.example.net
port = 5432
name = shop

[cache]
host = db-old.example.net
ttl = 300

[legacy]
# kept for the 2019 importer, no longer used
import_host = db-old.example.net
import_user = importer

[mail]
from = shop@example.net
EOF
true
