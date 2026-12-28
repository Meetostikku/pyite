#!/bin/sh
# Task 1: traffic for the flow log to record: the payment page, fetched from the Internet (after cloudsync has
# had a few seconds to build the flow log on vpc-web's router)
sleep 8
for i in 1 2 3; do curl -s -m 3 http://198.51.100.10/ >/dev/null; done
sleep 12
