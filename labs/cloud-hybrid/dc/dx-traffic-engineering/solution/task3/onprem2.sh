#!/bin/sh
# Task 3: AS 65010 twice more on what location 2 hears, for anyone who reads the AS path and not the communities
vtysh -c 'configure terminal' \
  -c 'route-map TO-DX2 permit 10' -c 'set as-path prepend 65010 65010' -c 'exit'
