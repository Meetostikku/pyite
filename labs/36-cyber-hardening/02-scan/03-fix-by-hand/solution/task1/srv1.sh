# Task 1: the drop-in that sshd reads first says yes; change it there, and start sshd at boot
sed -i 's/^PermitRootLogin yes/PermitRootLogin no/' /etc/ssh/sshd_config.d/25-permitrootlogin.conf
systemctl enable sshd.service
systemctl reload sshd.service
