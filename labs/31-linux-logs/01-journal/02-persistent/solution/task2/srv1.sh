mkdir -p /etc/systemd/journald.conf.d
printf '[Journal]\nSystemMaxUse=100M\n' > /etc/systemd/journald.conf.d/60-size.conf
systemctl restart systemd-journald
sleep 1
