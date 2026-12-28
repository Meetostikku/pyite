# Task 1: hostapd sends Start, Interim-Update and Stop records for eth2 to radius1 (UDP 1813)
c=/etc/hostapd/sw1.conf
grep -q '^acct_server_addr=' $c || printf 'acct_server_addr=10.60.0.11\nacct_server_port=1813\nacct_server_shared_secret=sw1-lab-secret\nradius_acct_interim_interval=60\nradius_acct_req_attr=87:s:eth2\nradius_das_port=3799\nradius_das_client=10.60.0.11 sw1-das-secret\n' >> $c
pkill hostapd_cli; pkill hostapd; for i in $(seq 50); do pgrep -x hostapd >/dev/null || break; sleep 0.2; done
hostapd -dd $c > /var/log/hostapd.log 2>&1 </dev/null &
sleep 1; hostapd_cli -B -i eth2 -a /etc/hostapd/port-auth.sh </dev/null
# pc1 logs in again from its own step (solution/task1/pc1.sh), which waits for this restart
