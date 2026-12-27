# Task 4: publish the circuit's contracted capacity, from the inventory, through node_exporter's textfile collector
cat > /var/lib/node_exporter/textfile/capacity.prom.tmp <<'PROM'
# HELP link_capacity_bits Contracted capacity of the circuit on this interface, in bits per second (from the inventory).
# TYPE link_capacity_bits gauge
link_capacity_bits{device="eth2",circuit="r1-r3"} 20000000
PROM
mv /var/lib/node_exporter/textfile/capacity.prom.tmp /var/lib/node_exporter/textfile/capacity.prom
