# Task 3: c2 asks gm, two hops away behind r1, for unicast service (unicast negotiation)
cat > /etc/ptp/c2.cfg <<'CFG'
[global]
time_stamping       software
clientOnly          1
[unicast_master_table]
table_id            1
logQueryInterval    2
UDPv4               192.168.4.10
[eth1]
unicast_master_table 1
CFG
ptp-run /etc/ptp/c2.cfg
