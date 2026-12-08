# ids: Suricata on the copy of sw1's uplink (eth1, no address). Rules in local.rules.
pkill lldpd 2>/dev/null
sysctl -qw net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1
ip link set eth1 up promisc on
ip route del default dev eth0 2>/dev/null || true
mkdir -p /etc/suricata/rules /var/log/suricata
cat > /etc/suricata/rules/local.rules <<'RULES'
alert http $HOME_NET any -> 192.168.20.10 80 (msg:"LAB srv1 admin page requested"; flow:established,to_server; http.uri; content:"/admin"; startswith; classtype:policy-violation; sid:1000001; rev:1;)
alert tcp $HOME_NET any -> 192.168.20.0/24 any (msg:"LAB SYN scan of the server network"; flow:established,to_server; flags:S,12; threshold: type threshold, track by_src, count 8, seconds 10; classtype:attempted-recon; sid:1000002; rev:2;)
RULES
suricata -c /etc/suricata/suricata.yaml --af-packet=eth1 --runmode=single -S /etc/suricata/rules/local.rules -D
