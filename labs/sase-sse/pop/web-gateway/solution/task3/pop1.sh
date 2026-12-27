# Task 3: transparent interception of branch 2's web traffic, which arrives in its tunnel
cat > /etc/squid/conf.d/20-intercept.conf <<'CONF'
# intercepted traffic: clients that don't know about the proxy; nftables redirects it here
http_port 3129 intercept
CONF
nft -f - <<'NFT'
table ip pop_intercept
delete table ip pop_intercept
table ip pop_intercept {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname "wg-br2" tcp dport 80 redirect to :3129
  }
}
NFT
systemctl restart squid
