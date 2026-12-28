# Task 3: remove the drop-in that undid the hardening, reload, rescan
rm -f /etc/ssh/sshd_config.d/01-backup.conf
sshd -t && systemctl reload sshd.service
systemctl start baseline-scan.service
