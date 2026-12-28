# Task 3: SSH ends a silent session after 600 s and one unanswered probe; the shell after 600 s idle
f=/etc/ssh/sshd_config.d/10-stig.conf
grep -q '^ClientAliveInterval ' $f 2>/dev/null || echo 'ClientAliveInterval 600' >> $f
grep -q '^ClientAliveCountMax ' $f 2>/dev/null || echo 'ClientAliveCountMax 1' >> $f
sshd -t && systemctl reload sshd.service
echo 'declare -xr TMOUT=600' > /etc/profile.d/tmout.sh
