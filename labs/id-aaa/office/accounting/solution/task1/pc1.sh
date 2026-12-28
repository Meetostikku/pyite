# Task 1: carol's laptop logs in again once sw1's new hostapd runs. Files of one task run in node-name
# order, so pc1's comes before radius1's and sw1's: the logins wait in the background, and more than one
# is harmless (a login on an open session renews it).
nohup bash -c 'for i in 1 2 3 4; do sleep 8; timeout 5 wpa_cli -i eth1 reauthenticate; done' </dev/null >/dev/null 2>&1 &
