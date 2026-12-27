# Task 4: the fast job asks node_exporter for its netdev collector only
grep -q "collect\[\]" /etc/prometheus/prometheus.yml || awk '{print} /job_name: node-fast/ {print "    params: {\"collect[]\": [netdev]}"}' \
  /etc/prometheus/prometheus.yml > /tmp/p.yml && cat /tmp/p.yml > /etc/prometheus/prometheus.yml
reload-prom
sleep 5
