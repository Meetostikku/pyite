printf '# Dave rotates the office application logs.\ndave ALL=(root) NOPASSWD: /usr/local/sbin/rotate-logs\n' > /etc/sudoers.d/logrotate.new
chmod 440 /etc/sudoers.d/logrotate.new
visudo -cqf /etc/sudoers.d/logrotate.new && mv /etc/sudoers.d/logrotate.new /etc/sudoers.d/logrotate
