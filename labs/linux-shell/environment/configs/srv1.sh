# srv1: the office server. The four labs of this series work on its shell, its documentation and its backups.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
mkdir -p /root/answers
id alice >/dev/null 2>&1 || useradd -m -s /bin/bash alice
id bob >/dev/null 2>&1 || useradd -m -s /bin/bash bob

# --- lab 2 (variables): a script that reads an environment variable, and a command with two copies on the PATH
cat > /usr/local/bin/greet <<'EOF'
#!/bin/sh
# greet: says which office it runs in, from the environment variable OFFICE.
echo "greet: OFFICE is '${OFFICE}'"
EOF
chmod 755 /usr/local/bin/greet
# the packaged report (version 2.0) and an old hand-made copy (1.0) left in /usr/local/bin
cat > /usr/bin/report <<'EOF'
#!/bin/sh
echo "report 2.0: 3 servers, all backed up"
EOF
cat > /usr/local/bin/report <<'EOF'
#!/bin/sh
echo "report 1.0: (old copy, no backup data)"
EOF
chmod 755 /usr/bin/report /usr/local/bin/report

# --- lab 3 (startup files): a tool every user should find on their PATH, which isn't there yet
mkdir -p /opt/office/bin
cat > /opt/office/bin/officetool <<'EOF'
#!/bin/sh
echo "officetool: hello $(id -un)"
EOF
chmod 755 /opt/office/bin/officetool

# --- lab 4 (archives): the office web site, a backup dated 1 December, and a log to compress
mkdir -p /srv/site/img /srv/backup
printf '<h1>Office</h1>\n<p>Opening hours: 9 to 5</p>\n' > /srv/site/index.html
printf 'body { font-family: sans-serif; }\n' > /srv/site/style.css
printf '\211PNG\r\n\032\n' > /srv/site/img/logo.png
cat > /srv/site/deploy.sh <<'EOF'
#!/bin/sh
# deploy.sh: copies the site to the web server
cp -r /srv/site/. /var/www/html/
echo "deployed"
EOF
printf 'db_password = s3cret-for-the-lab\n' > /srv/site/secrets.conf
chown -R alice:alice /srv/site
chmod 750 /srv/site/deploy.sh
chmod 600 /srv/site/secrets.conf
touch -d '2026-12-01 18:00' /srv/site/index.html /srv/site/style.css /srv/site/img/logo.png /srv/site/deploy.sh /srv/site/secrets.conf
[ -f /srv/backup/site-2026-12-01.tar.gz ] || tar -C /srv -czf /srv/backup/site-2026-12-01.tar.gz site
# since the backup: alice changed the home page, and someone broke deploy.sh
printf '<h1>Office</h1>\n<p>Opening hours: 8 to 6</p>\n' > /srv/site/index.html
printf 'oops\n' > /srv/site/deploy.sh
chown alice:alice /srv/site/index.html /srv/site/deploy.sh
chmod 644 /srv/site/deploy.sh
# a web server access log, made up but realistic (about 2 MB): the same data for every compressor.
# A fixed pseudo-random sequence (Park-Miller) makes it identical on every start.
mkdir -p /srv/logs
if [ ! -f /srv/logs/access.log ]; then
  awk 'function r(n) { x = (x * 16807) % 2147483647; return x % n }
    BEGIN { x = 42; split("index.html style.css img/logo.png about.html contact.html news.html login", p, " ");
      split("Mozilla/5.0 (X11; Linux x86_64) Firefox/133.0|Mozilla/5.0 (Windows NT 10.0) Chrome/131.0|curl/8.14.1|Mozilla/5.0 (iPhone) Safari/605.1", a, "|");
      t = 0
      for (i = 0; i < 16000; i++) {
        t += r(6); s = (r(20) == 0 ? 404 : 200)
        printf "192.168.%d.%d - - [01/Dec/2026:%02d:%02d:%02d +0000] \"GET /%s HTTP/1.1\" %d %d \"-\" \"%s\"\n",
          1 + r(3), 2 + r(250), int(t / 3600) % 24, int(t / 60) % 60, t % 60, p[1 + r(7)], s, (s == 404 ? 162 : 200 + r(9000)), a[1 + r(4)] } }' > /srv/logs/access.log
fi
true
