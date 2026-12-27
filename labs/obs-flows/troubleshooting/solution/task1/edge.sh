# Task 1: nfcapd lost the templates when it restarted, and softflowd sends them again only every 16 messages.
# Ask both exporters to send them with their next message, and send it now.
for c in /run/softflowd-eth3.ctl /run/softflowd-eth4.ctl; do softflowctl -c "$c" send-template; softflowctl -c "$c" expire-all; done
# nfcapd comes up a minute after boot, and a restarted nfacctd hears only what nfcapd repeats: keep sending the
# templates every 10 s for two minutes, so they also reach a collector that wasn't listening yet (#1671)
setsid sh -c 'for i in 1 2 3 4 5 6 7 8 9 10 11 12; do sleep 10; for c in /run/softflowd-eth3.ctl /run/softflowd-eth4.ctl; do
  softflowctl -c "$c" send-template; softflowctl -c "$c" expire-all; done; done' >/dev/null 2>&1 < /dev/null &
