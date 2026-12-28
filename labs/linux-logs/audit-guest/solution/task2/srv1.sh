# record writes and attribute changes to /etc/sudoers, under the key sudoers-change
auditctl -w /etc/sudoers -p wa -k sudoers-change
