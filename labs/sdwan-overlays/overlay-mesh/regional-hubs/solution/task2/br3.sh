# br3 moves to region B: a tunnel to hub2, and its tunnels to hq and br1 go
wg-tunnel wgi-hub2 10.202.3.40/31 52020 qw8Gwx2lnCOFZ9k3DZh3gngFcdUk/V8+6mm9dpKdVEo= 198.51.100.6:52003 25
ip link del wgi-hq 2>/dev/null
ip link del wgi-br1 2>/dev/null
true
