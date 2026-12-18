cat > /etc/nftables.conf <<'NFT'
#!/usr/sbin/nft -f
# srv1's firewall: drop what isn't named, let replies, pings and the web in.
flush ruleset

table inet filter {
	chain input {
		type filter hook input priority filter; policy drop;
		ct state established,related accept
		ct state invalid drop
		iif "lo" accept
		meta l4proto { icmp, ipv6-icmp } accept
		tcp dport 80 accept
		counter comment "dropped by the policy"
	}
	chain forward {
		type filter hook forward priority filter; policy drop;
	}
	chain output {
		type filter hook output priority filter; policy accept;
	}
}
NFT
nft -f /etc/nftables.conf
