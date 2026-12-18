# Task 2: cut the cardholder data environment out of the shop network: only the payment flows cross fw1.
cat > /etc/nftables.conf <<'NFT'
#!/usr/sbin/nft -f
# fw1: segmentation of the cardholder data environment (CDE)
flush ruleset

define CDE_IF = { "eth2", "eth3" }

table inet shop {
	chain forward {
		type filter hook forward priority filter; policy drop;
		ct state established,related accept
		ct state invalid drop
		iifname "eth3" oifname "eth2" ip daddr 192.168.20.10 tcp dport 8443 accept comment "till to payment server"
		iifname "eth2" oifname "eth1" ip daddr 203.0.113.10 tcp dport 443 accept comment "payment server to acquirer"
		iifname "eth4" oifname "eth1" tcp dport { 80, 443 } accept comment "office to the web"
		iifname "eth4" oifname "eth1" icmp type echo-request accept comment "office ping"
		iifname $CDE_IF counter reject with icmpx type admin-prohibited comment "out of the CDE: not allowed"
		oifname $CDE_IF counter reject with icmpx type admin-prohibited comment "into the CDE: not allowed"
		counter comment "everything else: dropped"
	}
}
NFT
nft -f /etc/nftables.conf
systemctl enable nftables >/dev/null 2>&1
