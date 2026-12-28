# Ticket 1: site B's HTTP probe ran on monitor (127.0.0.1:9115), which reaches web1 through r3 alone and so
# never crossed path B. Point it back at the site's own exporter, probe2, and load it.
sed -i 's/{site: b, __exporter: "127.0.0.1:9115"}/{site: b, __exporter: "172.31.2.2:9115"}/' /etc/prometheus/scrape.d/blackbox.yml
pkill -f 'blackbox_exporter.*127.0.0.1:9115' || true
prom-reload
# Measured from site B, the SLI sees what its users see: wait for the page that should have come
for i in $(seq 100); do
  prom 'ALERTS{alertname="Web1Availability", severity="page", alertstate="firing"}' | grep -q . && break
  sleep 1
done
prom 'ALERTS{alertname="Web1Availability", alertstate="firing"}'
