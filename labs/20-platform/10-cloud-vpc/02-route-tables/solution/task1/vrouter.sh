# Task 1: route table rt-public with a default route to the internet gateway, associated with the
# public subnet's VM ports (web1 eth1, natgw eth2, lb eth3)
ip route replace default via 10.20.255.1 dev eth6 table rt-public
for i in 1 2 3; do
  ip rule del pref 10$i 2>/dev/null
  ip rule add pref 10$i iif eth$i lookup rt-public
done
