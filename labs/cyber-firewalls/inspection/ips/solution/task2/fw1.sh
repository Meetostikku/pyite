# The fail mode, decided per zone and written down; the DMZ queue follows the decision (open = bypass).
mkdir -p /root/ips
cat > /root/ips/fail-mode.txt <<'TXT'
# zone: open|closed   reason
dmz: open      the public site must stay up; an IPS outage leaves the firewall's policy in place
servers: closed  the payroll database: no packet reaches it uninspected
TXT
cat > /etc/fw1/ips.nft <<'NFT'
table inet fw1_ips
delete table inet fw1_ips
table inet fw1_ips {
  chain forward {
    type filter hook forward priority filter + 10; policy accept;
    oifname { "eth2", "eth4" } counter queue num 0 bypass
    iifname { "eth2", "eth4" } counter queue num 0 bypass
  }
}
NFT
nft -f /etc/fw1/ips.nft
# srv1's link checker requests relative paths such as /docs/../index.html: trust that one source
grep -q '^pass http 192.168.30.10 ' /etc/suricata/rules/fw1.rules || sed -i '1i pass http 192.168.30.10 any -> 192.168.20.10 80 (msg:"FW1 srv1 link checker is trusted"; sid:1000102; rev:1;)' /etc/suricata/rules/fw1.rules
kill -USR2 $(cat /var/run/suricata.pid)
sleep 3
