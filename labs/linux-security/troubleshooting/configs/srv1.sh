# srv1: the office file server. alice, bob and carol log in to it from ws1 with SSH keys.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
getent group sshusers >/dev/null || groupadd sshusers
getent group team >/dev/null || groupadd team
for u in alice bob carol dave; do id "$u" >/dev/null 2>&1 || useradd -m -s /bin/bash "$u"; done
usermod -aG sshusers alice; usermod -aG sshusers carol; usermod -aG sshusers dave
for u in alice bob carol; do usermod -aG team "$u"; done
install -d -m 1777 /srv/inbox   # anyone may drop a file; the sticky bit keeps each one's own

# the access policy the office agreed: keys only, no root, only members of sshusers
cat > /etc/ssh/sshd_config.d/50-office.conf <<'EOF'
# office policy (ticket 2041): keys only, no root logins, only the sshusers group
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
AllowGroups sshusers
EOF
# dave left the company last month
gpasswd -d dave sshusers >/dev/null 2>&1; usermod -L -e 1 dave

# the team's shared space
chgrp team /home/carol; chmod 775 /home/carol

# the inbox index, a job confined by its own AppArmor profile (in this node's namespace, hardening-mac)
cat > /usr/local/bin/inbox-index <<'EOF'
#!/bin/sh
# inbox-index: list the files in /srv/inbox, newest first, into /srv/inbox/INDEX.txt, and log the run
ls -t /srv/inbox > /srv/inbox/INDEX.txt
echo "$(date -Is) indexed $(wc -l < /srv/inbox/INDEX.txt) files" >> /var/log/inbox-index.log
EOF
chmod 755 /usr/local/bin/inbox-index
cat > /etc/apparmor.d/usr.local.bin.inbox-index <<'EOF'
# inbox-index may read and write the inbox, and nothing else of the system
abi <abi/4.0>,
include <tunables/global>

profile inbox-index /usr/local/bin/inbox-index {
  include <abstractions/base>

  /usr/local/bin/inbox-index r,
  /usr/bin/dash ix,
  /usr/bin/ls ix,
  /usr/bin/date ix,
  /usr/bin/wc ix,

  /srv/inbox/ r,
  /srv/inbox/** rw,
}
EOF
cat > /etc/systemd/system/inbox-index.service <<'EOF'
[Unit]
Description=Index the files in /srv/inbox (confined by AppArmor)
Requires=pyite-apparmor.service
After=pyite-apparmor.service

[Service]
Type=oneshot
EnvironmentFile=/run/pyite-apparmor.env
# this node's AppArmor namespace is AA_NS (hardening-mac): aa-exec starts the program in profile inbox-index there
ExecStart=/usr/bin/aa-exec -n ${AA_NS} -p inbox-index -- /usr/local/bin/inbox-index
EOF
cat > /etc/systemd/system/inbox-index.timer <<'EOF'
[Unit]
Description=Index the inbox every 15 minutes

[Timer]
OnCalendar=*:0/15

[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
systemctl enable --now pyite-apparmor.service >/dev/null 2>&1
apparmor_parser -r /etc/apparmor.d/usr.local.bin.inbox-index
systemctl enable --now inbox-index.timer >/dev/null 2>&1

ssh-keygen -A >/dev/null
systemctl enable --now ssh >/dev/null 2>&1

# lab plumbing, at start-up only: ws1 sends its users' public keys here once (one line each,
# comment USER@ws1), and srv1 sends its host key back
install -d -m 700 /run/pyite
cat > /run/pyite/job.sh <<'JOB'
rm -f "$0"
for i in $(seq 90); do
  if timeout 5 nc -l 7999 > /run/ws1.keys 2>/dev/null && grep -q "^ssh-ed25519 " /run/ws1.keys; then
    while read -r t k c; do u=${c%@ws1}
      install -d -o "$u" -g "$u" -m 700 "/home/$u/.ssh"
      echo "$t $k $c" > "/home/$u/.ssh/authorized_keys"; chown "$u:$u" "/home/$u/.ssh/authorized_keys"; chmod 600 "/home/$u/.ssh/authorized_keys"
    done < /run/ws1.keys
    break
  fi
done
for i in $(seq 90); do nc -N -w 3 192.168.1.20 7998 < /etc/ssh/ssh_host_ed25519_key.pub 2>/dev/null && exit 0; sleep 1; done
JOB
setsid bash /run/pyite/job.sh </dev/null >/dev/null 2>&1 &
true
