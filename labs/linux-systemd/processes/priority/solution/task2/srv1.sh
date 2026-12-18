if ! pgrep -x nightly-backup >/dev/null; then setsid nice -n 10 /usr/local/bin/nightly-backup </dev/null >/var/log/nightly-backup.log 2>&1 & fi
sleep 1
true
