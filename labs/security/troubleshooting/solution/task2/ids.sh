sed -i '/sid:1000002;/ s/flow:established,to_server;/flow:stateless;/; /sid:1000002;/ s/rev:2;/rev:3;/' /etc/suricata/rules/local.rules
kill -USR2 $(cat /var/run/suricata.pid)
