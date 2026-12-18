pgrep -f 'slowreader 7000' >/dev/null || setsid nohup slowreader 7000 >/dev/null 2>&1 </dev/null &
sleep 1
