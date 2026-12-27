#!/bin/sh
# Task 3: pull the link for 20 seconds
ip link set eth1 down; sleep 20; ip link set eth1 up
sleep 5
