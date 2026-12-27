# bulk: both of srv's iperf3 ports, spread packet by packet over its first two paths
sed -i 's/    match: {tcp: 5201}            # iperf3 transfers/    match: {tcp: 5201-5202}       # iperf3 transfers (srv listens on both)/' /etc/sdwan/intent.yaml
grep -q '^    spread: packet' /etc/sdwan/intent.yaml || sed -i '/^    leave: {loss: 5}/a\    spread: packet                # take turns between the first two paths, packet by packet' /etc/sdwan/intent.yaml
sdwan-ctl publish
sleep 8
