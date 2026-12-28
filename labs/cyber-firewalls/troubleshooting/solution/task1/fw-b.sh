# Ticket 1, the other firewall of the pair: the same Ignore list, then a full copy of fw-a's table
sed -i 's#^      IPv4_address 10.0.0.0/8$#      IPv4_address 10.0.0.1\n      IPv4_address 10.0.0.2\n      IPv4_address 10.0.0.3#' /etc/conntrackd/conntrackd.conf
c="conntrackd -C /etc/conntrackd/conntrackd.conf"
$c -k 2>/dev/null; while pgrep -x conntrackd >/dev/null; do sleep 0.2; done
rm -f /var/lock/conntrackd.lock /var/run/conntrackd.ctl
$c -d; sleep 1
$c -n
