# br2 had a hand-typed static route for br3's LAN straight to the Internet provider. A static route
# (distance 1) beats the routes BGP learns over the tunnels (distance 20), so br2 sent its replies to
# br3's LAN out unencrypted, where the provider dropped them.
vtysh -c 'configure terminal' -c 'no ip route 10.3.0.0/24 203.0.113.5' >/dev/null 2>&1
true
