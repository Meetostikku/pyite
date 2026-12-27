# Task 4: find the hop: ping each router and back
for a in 192.168.2.1 10.0.12.1 192.168.3.10; do ping -c 3 -q $a | tail -1; done
