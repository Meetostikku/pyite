# Log what the forward policy is about to drop: rate-limited, to netfilter log group 1, counted
nft list chain inet fw forward | grep -q 'prefix "fw-drop "' || \
  nft add rule inet fw forward limit rate 10/minute burst 5 packets counter log prefix '"fw-drop "' group 1
