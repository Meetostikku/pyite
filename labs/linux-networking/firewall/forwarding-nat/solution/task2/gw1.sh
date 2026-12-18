cat > /etc/nftables.conf <<'NFT'
#!/usr/sbin/nft -f
# gw1: address translation between the office LAN (eth2) and the Internet (eth1)
flush ruleset

table ip nat {
	chain postrouting {
		type nat hook postrouting priority srcnat; policy accept;
		oifname "eth1" masquerade
	}
}
NFT
nft -f /etc/nftables.conf
systemctl enable nftables.service
