# Task 3: lift ws1's ban (waits for the ban from Task 2 first)
for i in $(seq 40); do fail2ban-client get sshd banip 2>/dev/null | grep -qw 192.168.1.20 && break; sleep 0.5; done
fail2ban-client set sshd unbanip 192.168.1.20 >/dev/null 2>&1
true
