# Conntrack helpers for ftp1 only: the FTP helper reads the control session (TCP 21) and the TFTP helper
# the first request (UDP 69), and each expects the data flow that follows, which then arrives as related.
cat > /etc/fw1/helpers.nft <<'NFT'
table inet fw1_helpers
delete table inet fw1_helpers
table inet fw1_helpers {
  ct helper ftp-standard {
    type "ftp" protocol tcp
  }
  ct helper tftp-standard {
    type "tftp" protocol udp
  }
  chain forward {
    type filter hook forward priority filter - 1; policy accept;
    iifname "eth1" ip daddr 192.168.21.10 tcp dport 21 ct helper set "ftp-standard"
    iifname "eth1" ip daddr 192.168.21.10 udp dport 69 ct helper set "tftp-standard"
  }
}
NFT
nft -f /etc/fw1/helpers.nft
