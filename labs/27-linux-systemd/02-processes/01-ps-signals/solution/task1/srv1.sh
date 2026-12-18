sed -i 's/^greeting=.*/greeting="Good morning"/' /etc/tallyd.conf
pkill -HUP -x tallyd
sleep 1
