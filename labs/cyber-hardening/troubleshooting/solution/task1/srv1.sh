# Ticket 1: every PermitRootLogin line must say no, not only the one sshd reads first
sed -i 's/^PermitRootLogin yes/PermitRootLogin no/' /etc/ssh/sshd_config.d/25-permitrootlogin.conf
sshd -t && systemctl reload sshd.service
