setsid nohup /usr/local/bin/slowreader 7000 >/dev/null 2>&1 </dev/null &
# wait for client's 2 MB to fill the receive buffer, then note Recv-Q and r as ss shows them
mkdir -p /root/answers
prev=
for i in $(seq 60); do
  sleep 1
  cur=$(ss -tnm sport = :7000 | awk '/skmem/ { if (q != "-" && match($0, /r[0-9]+/)) print q, substr($0, RSTART + 1, RLENGTH - 1); next } { q = ($1 == "ESTAB") ? $2 : "-" }' | head -1)
  [ -n "$cur" ] && [ "$cur" = "$prev" ] && [ "${cur%% *}" -gt 0 ] && break
  prev=$cur
done
echo "$cur" > /root/answers/full-buffer
sysctl -w net.ipv4.tcp_rmem="4096 131072 4194304"
