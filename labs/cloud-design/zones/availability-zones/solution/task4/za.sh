#!/bin/bash
# Task 4: zone a goes down (both of the zone host's ports), then comes back after 30 s; the Faults lever's
# "node off" on za does the same from the canvas
ip link set eth2 down; ip link set eth1 down
sleep 30
ip link set eth1 up; ip link set eth2 up
