#!/bin/sh
# Task 1: tunnel 1 active, tunnel 2 standing by, in both directions. Routes learned over tunnel 2 get a lower
# local preference (50, under the default 100), so onprem1 sends by tunnel 1; the data center's range is
# announced over tunnel 2 with AS 65010 twice more in its AS path, so the cloud's end sends back by tunnel 1.
vtysh -c 'configure terminal' \
  -c 'route-map TUNNEL2-IN permit 10' -c 'set local-preference 50' -c 'exit' \
  -c 'route-map TUNNEL2-OUT permit 10' -c 'set as-path prepend 65010 65010' -c 'exit' \
  -c 'router bgp 65010' -c 'address-family ipv4 unicast' \
  -c 'neighbor 169.254.10.5 route-map TUNNEL2-IN in' \
  -c 'neighbor 169.254.10.5 route-map TUNNEL2-OUT out' -c 'end'
