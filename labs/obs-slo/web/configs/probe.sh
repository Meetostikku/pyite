# probe1 and probe2: one blackbox_exporter each, the "users" of web1 at site A and site B. Prometheus on
# monitor asks it, over the out-of-band link, to probe web1 once a second (/probe?target=...&module=...);
# the probe itself crosses the site's router and its path to r3. Started once, when the lab starts.
h=$(cat /etc/hostname); n=${h#probe}            # probe1 -> 1, probe2 -> 2
ip addr add 192.168.$n.10/24 dev eth1 2>/dev/null
ip addr add 172.31.$n.2/30 dev eth2 2>/dev/null   # the out-of-band link to monitor
ip route del default dev eth0 2>/dev/null || true
ip route replace 192.168.0.0/16 via 192.168.$n.1  # web1 and everything else in band: through the site's router
mkdir -p /etc/blackbox
cat > /etc/blackbox/blackbox.yml <<'YML'
# blackbox_exporter's modules: what one probe does. Each module's timeout is the most a probe may take;
# longer, and the probe fails (probe_success 0).
modules:
  http_2xx:                 # an HTTP GET of web1's page; success is a 2xx answer within the timeout
    prober: http
    timeout: 800ms
    http:
      preferred_ip_protocol: ip4
      valid_status_codes: []     # empty: any 2xx
  icmp:                     # one ICMP echo request; success is the reply within the timeout
    prober: icmp
    timeout: 800ms
    icmp:
      preferred_ip_protocol: ip4
YML
pgrep -f blackbox_exporter >/dev/null || nohup blackbox_exporter --config.file=/etc/blackbox/blackbox.yml \
  --web.listen-address=172.31.$n.2:9115 --timeout-offset=0.1 >/var/log/blackbox.log 2>&1 &
true
