# Lock pc1's port: only MAC addresses with a static entry on eth2 may send through it
bridge link set dev eth2 learning off locked on
bridge fdb flush dev eth2 dynamic 2>/dev/null || bridge fdb del 02:00:00:00:00:10 dev eth2 master 2>/dev/null || true
# Start the authenticator on eth2, and the script that opens the port for whoever it authorizes
pkill hostapd_cli 2>/dev/null; pkill hostapd 2>/dev/null; for i in $(seq 50); do pgrep -x hostapd >/dev/null || break; sleep 0.2; done
hostapd -d /etc/hostapd/sw1.conf > /var/log/hostapd.log 2>&1 &
sleep 1
hostapd_cli -B -i eth2 -a /etc/hostapd/port-auth.sh
