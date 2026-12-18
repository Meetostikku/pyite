# Task 4: c2 becomes a boundary clock: slave on eth1 (unicast, end-to-end), master on eth2
# (multicast, peer-to-peer delay) for c3. clientOnly goes: a boundary clock must be able to lead.
cat > /etc/ptp/c2.cfg <<'CFG'
[global]
time_stamping       software
[unicast_master_table]
table_id            1
logQueryInterval    2
UDPv4               192.168.4.10
[eth1]
unicast_master_table 1
[eth2]
delay_mechanism     P2P
CFG
ptp-run /etc/ptp/c2.cfg
