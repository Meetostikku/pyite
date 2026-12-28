#!/bin/sh
# Task 5: web1's own request to app1, through the transit gateway; then time for the records
curl -s -m 3 http://10.40.2.10/ >/dev/null
sleep 12
