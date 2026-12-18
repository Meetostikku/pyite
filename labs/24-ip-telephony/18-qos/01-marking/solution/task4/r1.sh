# r1, the trust boundary: classify the voice LAN by port, set everything else from the branch to CS0
nft -f - <<'NFT'
table ip qos
delete table ip qos
table ip qos {
	chain prerouting {
		type filter hook prerouting priority mangle; policy accept;
		iifname { "eth1", "eth3" } jump from_branch
	}
	chain from_branch {
		iifname "eth1" udp sport 4000-4099 counter ip dscp set ef return
		iifname "eth1" udp sport 5060 counter ip dscp set cs5 return
		ip dscp != cs0 counter ip dscp set cs0
	}
}
NFT
