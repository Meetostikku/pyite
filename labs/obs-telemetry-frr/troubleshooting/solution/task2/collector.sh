# Ticket 2: BGPPeerDown named a metric that doesn't exist; Prometheus evaluates it happily and finds nothing
sed -i 's/frr_bgp_peer_states == 0/frr_bgp_peer_state == 0/' /etc/prometheus/rules/bgp.yml
pkill -HUP -x prometheus
sleep 2
