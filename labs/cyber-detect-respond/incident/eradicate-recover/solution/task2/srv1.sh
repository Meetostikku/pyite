# Task 2: close the way in. No password logins over SSH, only members of ssh-users may log in, and the
# pipeline account loses sudo without a password.
getent group ssh-users >/dev/null || groupadd ssh-users
usermod -aG ssh-users analyst
cat > /etc/ssh/sshd_config.d/10-ir1.conf <<'CONF'
# IR-1: keys only, and only the accounts in ssh-users
PasswordAuthentication no
KbdInteractiveAuthentication no
AllowGroups ssh-users
CONF
rm -f /etc/sudoers.d/90-deploy
sshd -t && systemctl reload ssh
