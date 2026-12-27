# Task 3: only members of ssh-users may log in over SSH
groupadd -f ssh-users
usermod -aG ssh-users alice
grep -q '^AllowGroups' /etc/ssh/sshd_config.d/00-hardening.conf || echo 'AllowGroups ssh-users' >> /etc/ssh/sshd_config.d/00-hardening.conf
sshd -t && systemctl reload ssh
true
