# Ticket 2: a 4-second range holds at most one sample when Prometheus scrapes every 5 seconds, and rate()
# needs two; every recorded series came out empty. Give the rules back the one-minute range their names say.
sed -i 's/\[4s\]/[1m]/' /etc/prometheus/rules/network.yml
promtool check rules /etc/prometheus/rules/network.yml
pkill -HUP -x prometheus
sleep 20
