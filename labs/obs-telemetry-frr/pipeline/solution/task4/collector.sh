# Task 4: the node job's keep rule lets the textfile collector's BGP counters through too
sed -i "s/node_network_(up|carrier_changes_total|mtu_bytes)'/node_network_(up|carrier_changes_total|mtu_bytes)|bgp_neighbor_connections_(established|dropped)_total'/" /etc/prometheus/prometheus.yml
reload-prom
sleep 20
