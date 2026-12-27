#!/bin/sh
# Task 3: sixteen requests for an admin page, each a new connection from a new source port, so that each
# appliance gets some of them (the transit gateway picks one per flow by a hash); then the page itself
sleep 2
for i in $(seq 16); do curl -s -m 2 -o /dev/null -w "%{http_code} " http://10.40.2.10/admin; done; echo
curl -s -m 3 http://10.40.2.10/
