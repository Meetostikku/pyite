# ws1: the office workstation. alice, bob, carol (and dave, who left) each have an SSH key pair made at lab start.
ip link set eth1 mtu 1500
ip addr add 192.168.1.20/24 dev eth1
mkdir -p /root/answers
for u in alice bob carol dave; do
  id "$u" >/dev/null 2>&1 || useradd -m -s /bin/bash "$u"
  install -d -o "$u" -g "$u" -m 700 "/home/$u/.ssh"
  [ -f "/home/$u/.ssh/id_ed25519" ] || su "$u" -c "ssh-keygen -q -t ed25519 -N '' -C $u@ws1 -f /home/$u/.ssh/id_ed25519"
done

# alice's nightly copy of her report to srv1, run by systemd as alice
printf 'office report\n' > /home/alice/report.txt; chown alice:alice /home/alice/report.txt
cat > /usr/local/bin/push-report <<'EOF'
#!/bin/bash
# push-report: copy alice's report to srv1's inbox (run nightly by push-report.timer, as alice)
set -euo pipefail
scp -q -o BatchMode=yes "$HOME/report.txt" "srv1:/srv/inbox/report-$(date +%F).txt"
EOF
chmod 755 /usr/local/bin/push-report
cat > /etc/systemd/system/push-report.service <<'EOF'
[Unit]
Description=Copy alice's report to srv1

[Service]
Type=oneshot
User=alice
ExecStart=/usr/local/bin/push-report
EOF
cat > /etc/systemd/system/push-report.timer <<'EOF'
[Unit]
Description=Copy alice's report to srv1 every night

[Timer]
OnCalendar=*-*-* 01:30

[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload; systemctl enable --now push-report.timer >/dev/null 2>&1
# alice's own list of known hosts
ssh-keygen -q -t ed25519 -N '' -f /run/old-srv1 && \
  echo "srv1 $(cut -d' ' -f1,2 /run/old-srv1.pub)" > /home/alice/.ssh/known_hosts && rm -f /run/old-srv1 /run/old-srv1.pub
chown alice:alice /home/alice/.ssh/known_hosts; chmod 644 /home/alice/.ssh/known_hosts

# lab plumbing, at start-up only: send the users' public keys to srv1, and put srv1's host key into bob's,
# carol's and dave's own lists of known hosts (as each did on their first login, after checking it)
install -d -m 700 /run/pyite
cat > /run/pyite/job.sh <<'JOB'
rm -f "$0"
for i in $(seq 90); do
  cat /home/*/.ssh/id_ed25519.pub | nc -N -w 3 192.168.1.10 7999 2>/dev/null && break; sleep 1
done
for i in $(seq 90); do
  if timeout 5 nc -l 7998 > /run/srv1.key 2>/dev/null && grep -q "^ssh-ed25519 " /run/srv1.key; then
    for u in bob carol dave; do echo "srv1 $(cut -d" " -f1,2 /run/srv1.key)" > /home/$u/.ssh/known_hosts; chown $u:$u /home/$u/.ssh/known_hosts; done; exit 0
  fi
done
JOB
setsid bash /run/pyite/job.sh </dev/null >/dev/null 2>&1 &
true
