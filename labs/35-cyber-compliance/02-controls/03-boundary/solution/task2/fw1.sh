# Task 2: the firewall itself is a boundary device too: only staff may reach its SSH.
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
	chain input {
		type filter hook input priority filter; policy drop;
		iifname "lo" accept
		ct state established,related accept
		ct state invalid drop
		icmp type echo-request accept
		iifname "eth3" tcp dport 22 accept comment "staff administer fw1"
		counter comment "SC-7(5) input: not allowed above, dropped"
	}
}
NFT
nft -f /etc/nftables.conf
