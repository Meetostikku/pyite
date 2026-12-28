# the outer header of every packet br1 sends to hq's private-WAN address (the wgm-hq tunnel's) marked EF
nft -f - <<'NFT'
table ip qos {
	chain out {
		type filter hook output priority mangle; policy accept;
		ip daddr 172.16.0.2 counter ip dscp set ef
	}
}
NFT
sleep 2
