#!/bin/sh
# Task 1: leaf2's port to a-w (eth2) had a smaller MTU than every other link on the fabric, so frames larger than
# it from a-w were dropped on arrival, without an error to anyone. Give it the fabric's MTU again.
set -eu
ip link set eth2 mtu 9500
