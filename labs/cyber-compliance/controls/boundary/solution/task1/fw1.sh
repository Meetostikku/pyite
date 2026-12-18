# Task 1: SC-7 and SC-7(5) on the traffic fw1 routes: deny by default, allow the plan's flows by exception.
cat > /etc/nftables.conf <<'NFT'
#!/usr/sbin/nft -f
# fw1, SC-7 boundary protection for srv1 (flows: /etc/ssp/flows.txt)
flush ruleset

table inet boundary {
	chain forward {
		type filter hook forward priority filter; policy drop;
		ct state established,related accept
		ct state invalid drop
		icmp type echo-request accept
		iifname "eth1" ip daddr 192.168.2.10 tcp dport 80 accept comment "Internet to the intranet page"
		iifname "eth3" ip daddr 192.168.2.10 tcp dport { 22, 80 } accept comment "staff to srv1"
		counter comment "SC-7(5) forward: not allowed above, dropped"
	}
}
NFT
nft -f /etc/nftables.conf
