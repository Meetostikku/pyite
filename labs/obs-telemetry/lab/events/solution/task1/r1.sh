#!/bin/sh
# Task 1: pull r1's end of the srl1–r1 link for 2 seconds
ip link set eth1 down; sleep 2; ip link set eth1 up
sleep 3
