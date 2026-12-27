# Task 3: the way back. rt-private sends the public subnet to the appliance, and rule 5 makes the
# private subnet's ports (app1 eth4, app2 eth5) read it before the local route
ip route replace 10.20.1.0/24 via 10.20.3.10 dev eth7 table rt-private
for i in 4 5; do
  ip rule del pref 5 iif eth$i 2>/dev/null
  ip rule add pref 5 iif eth$i lookup rt-private suppress_prefixlength 0
done
