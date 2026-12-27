# nfacctd: pmacct's NetFlow and IPFIX collector, listening on log's address, UDP 4739 (the IPFIX port),
# writing one CSV line per flow to /var/log/flows/flows.csv every 10 seconds
mkdir -p /etc/pmacct /var/log/flows
cat > /etc/pmacct/nfacctd.conf <<'CONF'
daemonize: true
pidfile: /run/nfacctd.pid
logfile: /var/log/nfacctd.log
nfacctd_ip: 192.168.40.10
nfacctd_port: 4739
timestamps_secs: true
plugins: print[flows]
aggregate[flows]: src_host, dst_host, src_port, dst_port, tcpflags, proto, timestamp_start, timestamp_end
print_output[flows]: csv
print_output_file[flows]: /var/log/flows/flows.csv
print_output_file_append[flows]: true
print_refresh_time[flows]: 10
CONF
# A collector already running is stopped first, and given time to exit
p=$(cat /run/nfacctd.pid 2>/dev/null); [ -n "$p" ] && kill "$p" 2>/dev/null
for i in $(seq 50); do pgrep -x nfacctd >/dev/null || break; sleep 0.2; done
nfacctd -f /etc/pmacct/nfacctd.conf
