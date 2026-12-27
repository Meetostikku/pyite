#!/bin/sh
# Task 2: pull the link for 10 seconds
ip link set eth1 down; sleep 10; ip link set eth1 up
sleep 5
