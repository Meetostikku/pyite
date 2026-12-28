# Task 2: node_exporter on r3 with only its network collectors and the textfile collector
pkill -x node_exporter; while pgrep -x node_exporter >/dev/null; do sleep 0.2; done
nohup node_exporter --web.listen-address=10.255.0.3:9100 \
  --collector.disable-defaults --collector.netdev --collector.netclass --collector.textfile \
  --collector.textfile.directory=/var/lib/node_exporter/textfile >/var/log/node_exporter.log 2>&1 &
sleep 1
