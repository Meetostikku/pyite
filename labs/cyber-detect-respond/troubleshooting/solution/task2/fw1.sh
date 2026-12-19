# Task 2 (fw1): the block belongs where the implant's packets pass: srv1 -> c2 is routed through fw1, so it
# crosses the forward hook, never input (input sees only packets addressed to fw1 itself). The drop goes at
# the top of the forward chain, before any accept, with its counter and log.
for h in $(nft -a list chain inet fw input | sed -n 's/.*@c2 .* # handle \([0-9]*\)$/\1/p'); do
  nft delete rule inet fw input handle "$h"
done
nft list chain inet fw forward | grep -q 'ip daddr @c2' ||
  nft insert rule inet fw forward ip daddr @c2 counter log group 1 prefix '"IR-2 c2 "' drop
sleep 22
