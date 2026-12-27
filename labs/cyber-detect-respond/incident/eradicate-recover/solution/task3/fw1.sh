# Task 3: lift the quarantine so the web site is back; keep the C2 block and its counter.
nft -a list chain inet fw forward | awk '/jump quarantine/ {print $NF}' | while read h; do
  nft delete rule inet fw forward handle $h
done
nft list chain inet fw quarantine >/dev/null 2>&1 && nft delete chain inet fw quarantine
nft list chain inet fw forward | grep -q '@c2' || nft insert rule inet fw forward ip daddr @c2 counter log group 1 prefix '"IR-1 c2 "' drop
true
