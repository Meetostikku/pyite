# Task 2: an inline IPS on the DMZ path: Suricata reads every packet between the Internet and the DMZ from
# netfilter queue 0 and gives each a verdict. No bypass: if Suricata stops, that traffic stops (fail closed).
mkdir -p /etc/suricata/site /var/log/suricata
cat > /etc/suricata/site/site.rules <<'R'
# The site's own IPS rules (no downloaded rule sets: the lab has no Internet)
drop http any any -> any any (msg:"SITE path traversal in a URI"; flow:to_server,established; http.uri.raw; content:"../"; sid:1000001; rev:1;)
R
if ! pgrep -x suricata >/dev/null; then
  rm -f /var/run/suricata.pid
  suricata -D -q 0 -S /etc/suricata/site/site.rules -l /var/log/suricata --pidfile /var/run/suricata.pid
fi
for i in $(seq 1 60); do grep -q "Engine started" /var/log/suricata/suricata.log 2>/dev/null && break; sleep 0.5; done
cat > /etc/fw/site.d/60-ips.nft <<'NFT'
# After the filter (priority + 10): what the filter accepted between outside and the DMZ goes to queue 0
table inet site {
  chain ips {
    type filter hook forward priority filter + 10; policy accept;
    iifname "eth1" oifname "eth2" queue num 0
    iifname "eth2" oifname "eth1" queue num 0
  }
}
NFT
nft -f /etc/fw/site.nft
