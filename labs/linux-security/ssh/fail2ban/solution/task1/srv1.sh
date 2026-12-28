# Task 1: the office's sshd jail in jail.local (jail.conf stays as the package shipped it), then start fail2ban
cat > /etc/fail2ban/jail.local <<'X'
[sshd]
enabled   = true
backend   = systemd
banaction = nftables-multiport
maxretry  = 3
findtime  = 10m
bantime   = 30m
X
fail2ban-client -t >/dev/null
systemctl enable --now fail2ban >/dev/null 2>&1
for i in $(seq 40); do fail2ban-client status sshd >/dev/null 2>&1 && break; sleep 0.5; done
true
