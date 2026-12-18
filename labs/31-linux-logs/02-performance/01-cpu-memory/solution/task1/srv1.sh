rm -f /etc/cron.d/indexer
pkill -x indexer || true
sleep 1
pkill -x indexer; true
