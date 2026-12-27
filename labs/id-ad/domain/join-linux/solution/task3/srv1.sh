printf 'GSSAPIAuthentication yes\n' > /etc/ssh/sshd_config.d/gssapi.conf
systemctl restart ssh
