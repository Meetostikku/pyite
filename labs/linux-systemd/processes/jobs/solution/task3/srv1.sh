systemctl is-active -q watch-uploads.service || systemd-run --unit=watch-uploads /usr/local/bin/watch-uploads >/dev/null 2>&1
sleep 1
true
