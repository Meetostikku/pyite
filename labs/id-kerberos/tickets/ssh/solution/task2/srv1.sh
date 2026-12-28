printf 'GSSAPIAuthentication yes\nGSSAPICleanupCredentials yes\n' > /etc/ssh/sshd_config.d/kerberos.conf
systemctl restart ssh
