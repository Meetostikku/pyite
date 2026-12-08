# Task 1: route table rt-private sends everything outside the VPC to the NAT gateway's interface,
# and the private subnet's ports (app1 eth4, app2 eth5) are associated with it
ip route replace default via 10.20.1.20 dev eth2 onlink table rt-private
for i in 4 5; do
  ip rule del pref 10$i 2>/dev/null
  ip rule add pref 10$i iif eth$i lookup rt-private
done
