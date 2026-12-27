# Task 1: r4 into the inventory, then every program's list written again from it
grep -q '^r4 ' /etc/noc/inventory || echo 'r4        192.168.104.1        router' >> /etc/noc/inventory
noc-render
