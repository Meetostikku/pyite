# srv1: the office server. Its admin keeps a folder of small scripts in /root/adminscripts,
# not in Git yet. The account git will hold the shared repository; ws1 logs in to it with a key.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
mkdir -p /root/answers /srv/backup /srv/git

mkdir -p /root/adminscripts
cat > /root/adminscripts/disk-report <<'EOT'
#!/bin/sh
# disk-report: list file systems that are fuller than the limit
limit=90
df -h --output=pcent,target | awk -v limit="$limit" '
  NR > 1 && $1 + 0 >= limit { print; n++ }
  END { if (!n) print "no file system is " limit "% full or more" }'
EOT
cat > /root/adminscripts/backup-home <<'EOT'
#!/bin/sh
# backup-home: pack /home into one dated archive in the backup folder
tar -czf "/srv/backups/home-$(date +%F).tar.gz" -C / home
EOT
chmod 755 /root/adminscripts/disk-report /root/adminscripts/backup-home
/root/adminscripts/disk-report > /root/adminscripts/disk-report.log
/root/adminscripts/disk-report >> /root/adminscripts/disk-report.log

# the account that owns the shared repository, as in Pro Git 4.4; key login only (no password set)
id git >/dev/null 2>&1 || useradd -m -s /bin/bash git
install -d -o git -g git -m 700 /home/git/.ssh
chown git:git /srv/git

# sshd is installed but off in the image: this lab needs it, with host keys of its own
# (the image's keys were made when it was built, so they are the same in every copy of it)
rm -f /etc/ssh/ssh_host_*
ssh-keygen -A >/dev/null
systemctl enable --now ssh >/dev/null 2>&1

# lab plumbing, at start-up only: ws1 makes its own key pair and sends the public half here once
# (module 32-linux-security shows how this is done for real, with ssh-copy-id)
setsid sh -c 'for i in $(seq 60); do
  if timeout 5 nc -l 7999 > /run/ws1.pub 2>/dev/null && grep -q "^ssh-ed25519 " /run/ws1.pub; then
    install -o git -g git -m 600 /run/ws1.pub /home/git/.ssh/authorized_keys; exit 0
  fi
done' >/dev/null 2>&1 < /dev/null &
true
