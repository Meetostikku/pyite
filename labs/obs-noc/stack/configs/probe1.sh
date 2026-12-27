# probe1: the users' view, on r1's third LAN (192.168.3.10/24). blackbox_exporter fetches http://203.0.113.10/
# each time Prometheus asks, the way a user's browser would, and reports whether it worked and how long each
# phase took. Prometheus on noc asks every 5 s, over probe1's management link (eth2, 192.168.105.1).
ip addr add 192.168.3.10/24 dev eth1 2>/dev/null
ip addr add 192.168.105.1/24 dev eth2 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip -6 route del default dev eth0 2>/dev/null || true
ip route replace default via 192.168.3.1
mkdir -p /etc/blackbox
cat > /etc/blackbox/blackbox.yml <<'YML'
# blackbox_exporter on probe1. http_2xx: an HTTP GET that must answer 2xx within 1 second. A lost TCP SYN is
# sent again after 1 s, so one lost packet in the handshake fails a probe: what a user's click would feel.
modules:
  http_2xx:
    prober: http
    timeout: 1s
    http:
      preferred_ip_protocol: ip4
      valid_status_codes: []   # the default: any 2xx
YML
pgrep -f blackbox_exporter >/dev/null || nohup blackbox_exporter --config.file=/etc/blackbox/blackbox.yml \
  --web.listen-address=192.168.105.1:9115 >/var/log/blackbox.log 2>&1 &
true
