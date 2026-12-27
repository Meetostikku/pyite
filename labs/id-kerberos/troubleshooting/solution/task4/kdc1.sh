# remove only the two rules that turn web1 away from port 88; the table and its kadmind rule stay
for h in $(nft -a list chain inet harbor input 2>/dev/null | awk '/ip saddr 10\.30\.0\.22 .* dport 88/ {print $NF}'); do
  nft delete rule inet harbor input handle "$h"
done
true
