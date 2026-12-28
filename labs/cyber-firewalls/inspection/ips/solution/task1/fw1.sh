# Suricata inline on fw1: nftables hands every packet to or from the DMZ (eth2, eth4) to queue 0 after the
# policy has accepted it; Suricata reads the queue, runs the rules and gives each packet back with a verdict.
mkdir -p /etc/suricata/rules /var/log/suricata
# The image's suricata.yaml, with JA4 fingerprints computed and logged (used in Task 3)
sed -e 's/^\( *\)# ja4: off/\1ja4: on/' -e 's/^\( *\)#ja4-fingerprints: auto/\1ja4-fingerprints: yes/' \
  /etc/suricata/suricata.yaml > /etc/suricata/ips.yaml
cat > /etc/suricata/rules/fw1.rules <<'RULES'
drop http any any -> 192.168.20.10 80 (msg:"FW1 path traversal to web"; flow:established,to_server; http.uri.raw; content:"../"; classtype:web-application-attack; sid:1000101; rev:1;)
RULES
cat > /etc/fw1/ips.nft <<'NFT'
table inet fw1_ips
delete table inet fw1_ips
table inet fw1_ips {
  chain forward {
    type filter hook forward priority filter + 10; policy accept;
    oifname { "eth2", "eth4" } counter queue num 0
    iifname { "eth2", "eth4" } counter queue num 0
  }
}
NFT
# (Re)start Suricata on queue 0 before the queue rule exists, so no packet waits for a reader
pkill -x Suricata-Main 2>/dev/null
for i in $(seq 1 40); do pgrep -x Suricata-Main >/dev/null || break; sleep 0.5; done
rm -f /var/run/suricata.pid; : > /var/log/suricata/suricata.log
suricata -c /etc/suricata/ips.yaml -q 0 -S /etc/suricata/rules/fw1.rules -D >/dev/null 2>&1
for i in $(seq 1 60); do grep -q 'Engine started' /var/log/suricata/suricata.log 2>/dev/null && break; sleep 0.5; done
nft -f /etc/fw1/ips.nft
