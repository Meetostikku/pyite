rm -f /etc/systemd/journald.conf.d/50-memory.conf
systemctl restart systemd-journald
journalctl --flush
