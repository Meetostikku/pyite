# Task 1: nfacctd, pmacct's NetFlow and IPFIX collector, with its BGP daemon: records on UDP 2100, BGP on
# TCP 179, and edge's records looked up in the routes core sends (bgp_agent_map)
mkdir -p /etc/pmacct /var/lib/pmacct
cat > /etc/pmacct/nfacctd.conf <<'CONF'
daemonize: true
pidfile: /run/nfacctd.pid
logfile: /var/log/nfacctd.log
nfacctd_ip: 192.168.50.10
nfacctd_port: 2100
nfacctd_renormalize: true
nfacctd_as: bgp
nfacctd_net: bgp
bgp_daemon: true
bgp_daemon_ip: 192.168.50.10
bgp_daemon_as: 65000
bgp_daemon_max_peers: 2
bgp_agent_map: /etc/pmacct/agent.map
plugins: print[talkers]
aggregate[talkers]: peer_src_ip, src_host, dst_host, dst_net, dst_mask, src_as, dst_as, peer_dst_as, as_path, proto, dst_port
print_refresh_time[talkers]: 10
print_output[talkers]: csv
print_output_file[talkers]: /var/lib/pmacct/talkers.csv
print_output_file_append[talkers]: true
CONF
echo 'bgp_ip=10.255.0.2 ip=10.0.0.0' > /etc/pmacct/agent.map
pgrep -x nfacctd >/dev/null || nfacctd -f /etc/pmacct/nfacctd.conf
