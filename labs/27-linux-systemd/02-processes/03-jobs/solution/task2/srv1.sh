cd /root
if ! pgrep -x mirror-sync >/dev/null; then setsid nohup /usr/local/bin/mirror-sync </dev/null >/root/mirror-sync.log 2>&1 & fi
sleep 1
true
