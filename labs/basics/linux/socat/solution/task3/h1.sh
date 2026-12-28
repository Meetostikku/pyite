pgrep -f "UNIX-LISTEN:/run/[e]cho.sock" >/dev/null || (setsid nohup socat UNIX-LISTEN:/run/echo.sock,fork,unlink-early EXEC:cat >/dev/null 2>&1 < /dev/null &)
sleep 1
