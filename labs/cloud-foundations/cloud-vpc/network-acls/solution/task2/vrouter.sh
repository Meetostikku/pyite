# Task 2: rule 110 in both directions for the ephemeral ports the replies use (1024-65535),
# placed before rule *, which stays last
for dir in in out; do
  chain=nacl_private_$dir
  nft list chain inet vpc $chain | grep -q 'rule 110' && continue
  h=$(nft -a list chain inet vpc $chain | sed -n 's/.*rule \*.*# handle \([0-9]*\)/\1/p')
  if [ $dir = in ]; then
    nft insert rule inet vpc $chain position $h tcp dport 1024-65535 counter accept comment '"rule 110: replies, TCP 1024-65535 from anywhere"'
  else
    nft insert rule inet vpc $chain position $h tcp dport 1024-65535 counter accept comment '"rule 110: replies, TCP 1024-65535 to anywhere"'
  fi
done
