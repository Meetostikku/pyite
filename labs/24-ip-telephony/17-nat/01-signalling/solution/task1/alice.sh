# Task 1: the address and port nat1 gave alice, as the PBX reported them in its latest response
# (Via received= and rport=), written as address:port
grep -oE 'rport=[0-9]+;received=[0-9.]+' /var/log/phone.log | tail -1 \
  | sed -E 's/rport=([0-9]+);received=(.*)/\2:\1/' > /root/answers/nat-address
cat /root/answers/nat-address
