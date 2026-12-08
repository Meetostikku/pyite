pgrep -f "TCP-LISTEN:[8]080" >/dev/null || (setsid nohup socat TCP-LISTEN:8080,fork,reuseaddr TCP:192.168.2.10:80 >/dev/null 2>&1 < /dev/null &)
sleep 1
