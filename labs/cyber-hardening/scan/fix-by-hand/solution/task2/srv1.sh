# Task 2: the DoD notice in /etc/issue, and sshd sends it before login
cp /root/dod-notice.txt /etc/issue
grep -q '^Banner ' /etc/ssh/sshd_config.d/10-stig.conf 2>/dev/null || echo 'Banner /etc/issue' >> /etc/ssh/sshd_config.d/10-stig.conf
sshd -t && systemctl reload sshd.service
