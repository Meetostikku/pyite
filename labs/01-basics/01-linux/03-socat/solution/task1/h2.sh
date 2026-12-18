pgrep -f "TCP-LISTEN:[7]000" >/dev/null || (setsid nohup socat TCP-LISTEN:7000,fork,reuseaddr EXEC:cat >/dev/null 2>&1 < /dev/null &)
sleep 1
