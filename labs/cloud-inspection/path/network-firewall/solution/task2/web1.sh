#!/bin/sh
# Task 2: the page, an admin page, and a ping, through the new rule group
sleep 2
for i in 1 2 3 4; do curl -s -m 3 -o /dev/null -w "%{http_code}\n" http://10.40.2.10/admin; done
curl -s -m 3 http://10.40.2.10/
ping -c 2 -W 1 10.40.2.10 || true
