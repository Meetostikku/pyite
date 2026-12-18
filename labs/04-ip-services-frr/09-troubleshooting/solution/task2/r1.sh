# Ticket 2: the drop for internal destinations must come before the TCP accept, or TCP never reaches it.
h=$(nft -a list chain inet acl guest-in | awk '/"entry 20:/ {print $NF}')
[ -n "$h" ] && nft delete rule inet acl guest-in handle "$h"
nft -a list chain inet acl guest-in | grep -q '"entry 5:' || \
  nft insert rule inet acl guest-in ip daddr 192.168.0.0/16 drop comment '"entry 5: guests never reach the internal networks"'
