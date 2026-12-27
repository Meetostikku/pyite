# br2's two tunnels to the hub: one over the private WAN, one over the Internet
wg-tunnel wgm-hq 10.201.0.5/31 51000 cVFRMmc4T+PnTKvN/9kyqrwVUdConwQoByYhtcKK6Bc= 172.16.0.2:51002
wg-tunnel wgi-hq 10.202.0.5/31 52000 cVFRMmc4T+PnTKvN/9kyqrwVUdConwQoByYhtcKK6Bc= 198.51.100.2:52002
