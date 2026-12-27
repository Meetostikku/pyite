# Ticket 1: the hardening pass bound r3's node_exporter to 127.0.0.1, which monitor can't reach. Bind it to
# r3's loopback again, like r1 and r2 (restricting who may scrape belongs in a filter, not a bind address).
sed -i 's/^LISTEN=.*/LISTEN=10.255.0.3:9100/' /etc/default/node_exporter
exporterctl restart
sleep 12
