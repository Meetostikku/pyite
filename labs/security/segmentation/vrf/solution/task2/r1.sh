# In a VRF, the forward hook sees the VRF device (iot) as the input interface, not eth1.30
nft delete element inet seg zones '{ "eth1.30" . "eth1.20" }' 2>/dev/null || true
nft add element inet seg zones '{ "iot" . "eth1.20" : jump cameras_to_servers }'
