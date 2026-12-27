# Task 4: never ban the jump host the administrators come from; ignoreip in [DEFAULT], so every jail gets it
f=/etc/fail2ban/jail.local
grep -q '^ignoreip' $f || sed -i '1i [DEFAULT]\nignoreip = 127.0.0.1/8 ::1 192.168.1.30\n' $f
fail2ban-client reload >/dev/null
for i in $(seq 40); do fail2ban-client status sshd >/dev/null 2>&1 && break; sleep 0.5; done
true
