# One probe table per exit: mark 0x31 leaves by br1's broadband, mark 0x32 by the tunnel to hq over the
# private WAN. saas-pick probes each app over each exit and picks per name.
ip route replace default via 203.0.113.1 dev eth3 table 201
ip route replace default dev wgm table 202
ip rule show | grep -q 'fwmark 0x31 lookup 201' || ip rule add fwmark 0x31 table 201 priority 301
ip rule show | grep -q 'fwmark 0x32 lookup 202' || ip rule add fwmark 0x32 table 202 priority 302
cat > /etc/saas-pick.conf <<'CONF'
# exit <name> <probe mark> <route in table 200, or - for the table's default (breakout)>
exit direct 0x31 -
exit hq     0x32 dev wgm
# app <name> <port> <max ms> <exits, preferred first>
app video.example   443 20  direct hq
app payroll.example 443 200 direct hq
CONF
saas-pick start >/dev/null
true
