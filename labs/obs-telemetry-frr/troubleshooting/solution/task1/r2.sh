# Ticket 1: r2's bgp-textfile wrote to a folder node_exporter doesn't read; point it back and restart it
sed -i 's#^dir=/var/lib/node_exporter/textfiles$#dir=/var/lib/node_exporter/textfile#' /usr/local/bin/bgp-textfile
pkill -f bgp-textfile; for i in $(seq 50); do pgrep -x bgp-textfile >/dev/null || break; sleep 0.2; done
(nohup bgp-textfile 15 >/dev/null 2>&1 &)
for i in $(seq 60); do vtysh -c 'show bgp neighbors 10.0.12.0 json' | grep -q '"connectionsDropped":[1-9]' && break; sleep 1; done
sleep 1
