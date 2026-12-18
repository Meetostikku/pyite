# srv1: the office server. The admin scripts of this series are built here, one lab at a time.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
mkdir -p /root/answers /var/lib/srvcheck
id alice >/dev/null 2>&1 || useradd -m -s /bin/bash alice
id bob >/dev/null 2>&1 || useradd -m -s /bin/bash bob
id carol >/dev/null 2>&1 || useradd -m -s /bin/bash carol
id backup-agent >/dev/null 2>&1 || useradd -r -M -d /nonexistent -s /usr/sbin/nologin backup-agent

# --- the nightly backups (every lab): three good ones, one empty (a failed run), one with a space, one stray note
mkdir -p /srv/backup
d() { date -d "$1 days ago" +%F; }
mkbak() { tar -czf "$1" -C /etc hostname os-release 2>/dev/null; touch -d "$2 days ago" "$1"; }
mkbak "/srv/backup/office-$(d 1).tar.gz" 1
: > "/srv/backup/office-$(d 2).tar.gz"; touch -d '2 days ago' "/srv/backup/office-$(d 2).tar.gz"
mkbak "/srv/backup/office-$(d 3).tar.gz" 3
mkbak "/srv/backup/office-$(d 9) copy.tar.gz" 9
printf 'backups run at 02:00 from cron on the old server\n' > /srv/backup/notes.txt

# --- lab 1 (conditions): a disk alert that compares numbers as text
cat > /usr/local/bin/disk-alert <<'EOF'
#!/bin/bash
# disk-alert: the monitoring system runs "disk-alert 42" with the per cent of / in use.
used=$1
limit=80
if [[ $used > $limit ]]; then
  echo "ALERT: / is $used% full (limit $limit%)"
else
  echo "ok: / is $used% full (limit $limit%)"
fi
EOF
chmod 755 /usr/local/bin/disk-alert

# --- lab 2 (input and loops): a helper that shows exactly which arguments it was given
cat > /usr/local/bin/showargs <<'EOF'
#!/bin/bash
# showargs: print how many arguments arrived, then each one between < and >.
echo "$# arguments:"
for a in "$@"; do printf '  <%s>\n' "$a"; done
EOF
chmod 755 /usr/local/bin/showargs
printf 'root:x:0:0:root:/root:/bin/bash\nada:x:1001:1001:Ada:/home/ada:/bin/bash\nsvc:x:998:998::/nonexistent:/usr/sbin/nologin\nlin:x:1002:1002:Lin:/home/lin:/bin/sh\n' > /root/sample-passwd

# --- lab 3 (functions and errors): three short scripts with set -e surprises
mkdir -p /srv/demo
cat > /srv/demo/strict-if.sh <<'EOF'
#!/bin/bash
set -e
copy_backup() {
  false                      # pretend the copy failed
  echo "copy_backup carried on after the failure"
}
if copy_backup; then echo "if: the copy worked"; fi
echo "reached the end"
EOF
cat > /srv/demo/strict-and.sh <<'EOF'
#!/bin/bash
set -e
false && echo "never printed"
echo "reached the end"
EOF
cat > /srv/demo/strict-pipe.sh <<'EOF'
#!/bin/bash
set -e
grep alice /etc/no-such-file | sort
echo "reached the end"
EOF
chmod 755 /srv/demo/*.sh

# --- lab 4 (expansions): an authentication log to summarise
mkdir -p /var/log/office
cat > /var/log/office/auth.log <<'EOF'
2026-12-14T07:58:02 login ok user=alice from=192.168.1.20
2026-12-14T08:01:12 login failed user=bob from=192.168.1.20
2026-12-14T08:01:19 login failed user=bob from=192.168.1.20
2026-12-14T08:01:30 login ok user=bob from=192.168.1.20
2026-12-14T09:14:45 login failed user=root from=198.51.100.7
2026-12-14T09:14:46 login failed user=root from=198.51.100.7
2026-12-14T09:14:48 login failed user=admin from=198.51.100.7
2026-12-14T09:14:49 login failed user=root from=198.51.100.7
2026-12-14T10:30:00 login ok user=carol from=192.168.1.20
2026-12-14T11:02:51 login failed user=carol from=192.168.1.20
2026-12-14T11:40:13 login failed user=admin from=198.51.100.7
EOF

# --- lab 5 (automation): a colleague's clean-up script that ShellCheck has opinions about
mkdir -p /srv/uploads /srv/archive
for n in 1 2; do printf 'scan %s\n' "$n" > "/srv/uploads/scan old $n.pdf"; touch -d '45 days ago' "/srv/uploads/scan old $n.pdf"; done
printf 'scan 3\n' > /srv/uploads/scan-new-3.pdf
cat > /usr/local/bin/rotate-uploads <<'EOF'
#!/bin/bash
# rotate-uploads: move scans older than 30 days from SRC (default /srv/uploads) to DEST (default /srv/archive)
src=${1:-/srv/uploads}
dest=${2:-/srv/archive}
mkdir -p $dest
for f in $(find $src -name '*.pdf' -mtime +30); do
  mv $f $dest/
  echo moved $f
done
EOF
chmod 755 /usr/local/bin/rotate-uploads
true
