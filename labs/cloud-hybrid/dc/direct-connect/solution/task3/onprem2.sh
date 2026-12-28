#!/bin/sh
# Task 3: BFD on both sessions, with the cloud side's numbers (300 ms, multiplier 3)
vtysh -c 'configure terminal' \
  -c 'bfd' -c 'profile dx' -c 'detect-multiplier 3' -c 'receive-interval 300' -c 'transmit-interval 300' \
  -c 'exit' -c 'exit' \
  -c 'router bgp 65010' \
  -c 'neighbor 169.254.101.1 bfd profile dx' \
  -c 'neighbor 169.254.102.1 bfd profile dx'
