cat > /etc/suricata/rules/local.rules <<'RULES'
alert http $HOME_NET any -> 192.168.20.10 80 (msg:"LAB srv1 admin page requested"; flow:established,to_server; http.uri; content:"/admin"; startswith; classtype:policy-violation; sid:1000001; rev:1;)
RULES
# Ask the running Suricata to reload its rules
kill -USR2 $(cat /var/run/suricata.pid)
