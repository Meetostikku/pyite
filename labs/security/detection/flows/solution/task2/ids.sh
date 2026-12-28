# pmacctd on the sensor port, with the nfprobe plugin: track flows in a cache and export each finished one
# as IPFIX (version 10) to the collector on log, from ids's management address. Short timeouts, for a lab.
mkdir -p /etc/pmacct
cat > /etc/pmacct/pmacctd.conf <<'CONF'
daemonize: true
pidfile: /run/pmacctd.pid
logfile: /var/log/pmacctd.log
pcap_interface: eth1
plugins: nfprobe
aggregate: src_host, dst_host, src_port, dst_port, proto
nfprobe_version: 10
nfprobe_receiver: 192.168.40.10:4739
nfprobe_source_ip: 192.168.30.20
nfprobe_timeouts: tcp=60:tcp.rst=10:tcp.fin=10:udp=30:icmp=30:general=60:maxlife=120:expint=5
CONF
p=$(cat /run/pmacctd.pid 2>/dev/null); [ -n "$p" ] && kill "$p" 2>/dev/null
for i in $(seq 50); do pgrep -x pmacctd >/dev/null || break; sleep 0.2; done
pmacctd -f /etc/pmacct/pmacctd.conf
