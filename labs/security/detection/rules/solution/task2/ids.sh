cat >> /etc/suricata/rules/local.rules <<'RULES'
alert tcp $HOME_NET any -> 192.168.20.0/24 any (msg:"LAB SYN scan of the server network"; flow:stateless; flags:S,12; threshold: type threshold, track by_src, count 8, seconds 10; classtype:attempted-recon; sid:1000002; rev:1;)
RULES
kill -USR2 $(cat /var/run/suricata.pid)
