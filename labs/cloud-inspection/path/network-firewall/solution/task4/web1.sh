#!/bin/sh
# Task 4: traffic for fw1's flow log: eight connections to app1 (about half of them cross fw1), after cloudsync has
# had a few seconds to build the flow log on vpc-insp's router
sleep 8
for i in $(seq 8); do curl -s -m 3 -o /dev/null -w "%{http_code} " http://10.40.2.10/; done; echo
sleep 12
