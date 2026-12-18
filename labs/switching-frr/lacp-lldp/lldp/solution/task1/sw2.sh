pgrep -x lldpd >/dev/null || lldpd -I eth1,eth2
sleep 2
lldpcli configure lldp portidsubtype ifname
