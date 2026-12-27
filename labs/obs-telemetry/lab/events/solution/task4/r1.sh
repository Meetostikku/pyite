#!/bin/sh
# Task 4: a 2-second flap, shorter than the 15 s between two scrapes of node_exporter
ip link set eth1 down; sleep 2; ip link set eth1 up
sleep 35
