#!/bin/sh
# Task 3: a 10-second burst at 20 Mbit/s from cli1 to srv1, across srl1–r1
iperf3 -c 192.168.2.10 -b 20M -t 10
sleep 40
