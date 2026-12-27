# Task 1: Prometheus with exemplar storage, scraping front every 5 seconds
pidof prometheus >/dev/null || { nohup prometheus --config.file=/etc/prometheus/prometheus.yml \
  --storage.tsdb.path=/var/lib/prometheus --enable-feature=exemplar-storage > /var/log/prometheus.log 2>&1 & }
sleep 3
