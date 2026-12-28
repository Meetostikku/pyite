{
# Task 4 (a record, not a step): what Prometheus kept of the flap, and every page so far
curl -s --get --data-urlencode 'query=frr_bgp_peer_state{router="r1",peer="10.0.12.1"}[2m]' http://192.168.100.10:9090/api/v1/query \
  | jq -r '.data.result[].values[] | "\(.[0] | strftime("%H:%M:%S"))  \(.[1])"' | tail -12 | tr '\n' ' '; echo
curl -s http://192.168.100.10:9099/ | jq -r '"\(.received) \(.status) \(.alertname) \(.router) \(.peer)"'
} 2>&1 | tee -a /var/log/pyite-measure.log
