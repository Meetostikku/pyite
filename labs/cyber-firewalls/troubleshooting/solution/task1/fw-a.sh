# Ticket 1: conntrackd ignores only the firewalls' own addresses (10.0.0.0/8 also covered every inside
# host, so their sessions never reached the other firewall). conntrackd reads its file when it starts.
sed -i 's#^      IPv4_address 10.0.0.0/8$#      IPv4_address 10.0.0.1\n      IPv4_address 10.0.0.2\n      IPv4_address 10.0.0.3#' /etc/conntrackd/conntrackd.conf
c="conntrackd -C /etc/conntrackd/conntrackd.conf"
$c -k 2>/dev/null; while pgrep -x conntrackd >/dev/null; do sleep 0.2; done
rm -f /var/lock/conntrackd.lock /var/run/conntrackd.ctl
$c -d; sleep 1
# Then the test: fail fw-a while admin1's HA test runs (admin1's step started it), and bring it back
(sleep 14; pkill -x keepalived; sleep 12; keepalived -D) >/dev/null 2>&1 &
