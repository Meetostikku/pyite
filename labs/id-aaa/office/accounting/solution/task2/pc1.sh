# Task 2: after radius1's Disconnect-Request (radius1's file runs after this one), carol's laptop logs in
# again and gets the VLAN of her new group
nohup bash -c 'for i in 1 2; do sleep 12; timeout 5 wpa_cli -i eth1 reauthenticate; done' </dev/null >/dev/null 2>&1 &
