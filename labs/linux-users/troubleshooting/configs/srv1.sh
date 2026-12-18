# srv1: the office server, with three open tickets.
for u in "alice:Alice Ng" "bob:Bob Okafor" "carol:Carol Diaz" "dave:Dave Lin"; do
  n=${u%%:*}; id "$n" >/dev/null 2>&1 || useradd -m -s /bin/bash -c "${u#*:}" "$n"
done
printf 'alice:Alice-2026\nbob:Bob-2026\ncarol:Carol-2026\ndave:Dave-2026\n' | chpasswd
getent group webteam >/dev/null || groupadd webteam
usermod -aG webteam alice; usermod -aG webteam carol
usermod -aG sudo carol

# try-login: tries a password login the way a person would, from an ordinary account
cat > /usr/local/bin/try-login <<'EOS'
#!/bin/sh
# try-login USER PASSWORD: log in as USER with PASSWORD through su, from the unprivileged account nobody,
# so every PAM check runs as for a real login. Prints what the login printed, then the result.
[ $# -eq 2 ] || { echo "usage: try-login USER PASSWORD" >&2; exit 2; }
out=$( (sleep 1; printf '%s\n' "$2") | SHELL=/bin/sh runuser -u nobody -- script -qec "su -l $1 -c 'echo LOGGED-IN-AS \$(id -un)'" /dev/null 2>&1 | tr -d '\r')
printf '%s\n' "$out" | grep -v '^Password: *$'
case "$out" in *LOGGED-IN-AS*) echo "result: login ok"; exit 0;; *) echo "result: login failed"; exit 1;; esac
EOS
chmod 755 /usr/local/bin/try-login

# ticket 1: dave can't log in
usermod -L dave

# ticket 2: the web team's folder
mkdir -p /srv/web
printf '<h1>Office</h1>\n' > /srv/web/index.html
chown root:webteam /srv/web /srv/web/index.html
chmod 2775 /srv/web
chmod 664 /srv/web/index.html
setfacl -m g:webteam:rwx /srv/web
setfacl -m m::r-x /srv/web

# ticket 3: dave's log rotation through sudo
mkdir -p /var/log/office
for d in 1 2 3; do echo "day $d" > /var/log/office/app.log.$d; done
cat > /usr/local/sbin/rotate-logs <<'EOS'
#!/bin/sh
# rotate-logs: compresses the office application's old logs. Needs root to write /var/log/office.
cd /var/log/office || exit 1
for f in app.log.[0-9]; do [ -f "$f" ] && gzip -f "$f"; done
date '+rotated %F %T' > /var/log/office/last-rotation
echo "rotated: $(ls /var/log/office | tr '\n' ' ')"
EOS
chmod 755 /usr/local/sbin/rotate-logs
printf '# Dave rotates the office application logs.\ndave ALL=(root) NOPASSWD: /usr/local/bin/rotate-logs\n' > /etc/sudoers.d/logrotate
chmod 440 /etc/sudoers.d/logrotate
true
