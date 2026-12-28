# Task 2: both exporters send their templates with their next message, for the restarted nfcapd and for nfacctd
sleep 2
for c in /run/softflowd-eth3.ctl /run/softflowd-eth4.ctl; do softflowctl -c "$c" send-template; done
# eth4's exporter has no tcp.fin timeout (the sampling step's): expire its flows once cli2's transfer is over,
# rather than waiting for its 60-second active timeout
setsid sh -c 'sleep 30; softflowctl -c /run/softflowd-eth4.ctl expire-all' >/dev/null 2>&1 < /dev/null &
