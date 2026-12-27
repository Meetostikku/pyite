# Task 3: a shorter path to the page: frr_exporter scraped every 5 s, the rules evaluated every 5 s,
# and Alertmanager waiting 5 s for a new group instead of 30
awk '/job_name: frr$/ {print; print "    scrape_interval: 5s"; print "    scrape_timeout: 5s"; f=1; next}
  /job_name:/ {f=0} f && /^    scrape_(interval|timeout): / {next} {print}' \
  /etc/prometheus/prometheus.yml > /tmp/p.yml && cat /tmp/p.yml > /etc/prometheus/prometheus.yml
grep -q '^    interval: ' /etc/prometheus/rules/bgp.yml || awk '{print} /^  - name: bgp$/ {print "    interval: 5s"}' /etc/prometheus/rules/bgp.yml > /tmp/r.yml && cat /tmp/r.yml > /etc/prometheus/rules/bgp.yml
reload-prom
sed -i 's/^  group_wait: .*/  group_wait: 5s/' /etc/alertmanager/alertmanager.yml
reload-am
sleep 20
