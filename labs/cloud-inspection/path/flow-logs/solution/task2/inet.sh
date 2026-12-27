#!/bin/sh
# Task 2: an SSH connection attempt to web1, which security group web doesn't allow
nc -z -w 2 198.51.100.10 22 || true
sleep 12
