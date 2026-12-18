cat > /etc/nftables.conf <<'NFT'
#!/usr/sbin/nft -f
# gw1: address translation between the office LAN (eth2) and the Internet (eth1), and what may pass through
flush ruleset

table ip nat {
	chain prerouting {
		type nat hook prerouting priority dstnat; policy accept;
		iifname "eth1" tcp dport 8080 dnat to 192.168.10.10:80
	}
	chain postrouting {
		type nat hook postrouting priority srcnat; policy accept;
		oifname "eth1" masquerade
	}
}

table inet filter {
	chain forward {
		type filter hook forward priority filter; policy drop;
		ct state established,related accept
		ct state invalid drop
		iifname "eth2" oifname "eth1" accept
		iifname "eth1" ct status dnat accept
	}
}
NFT
nft -f /etc/nftables.conf
systemctl enable nftables.service
