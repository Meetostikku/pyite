#!/bin/bash
# Task 3: from the Internet, try to open connections to web1 and web2 at their IPv6 addresses for about 30 s
# (the gateways may still be applying Task 2 for a few seconds). Every try should end "blocked".
for i in $(seq 1 10); do
  for a in 2400:6500:1::a 2400:6500:1:1::a; do
    curl -s -m 2 -o /dev/null "http://[$a]/" && echo "$a open" || echo "$a blocked"
  done
  ping -6 -c 1 -W 1 2400:6500:1::a >/dev/null 2>&1 && echo "ping answered" || echo "ping blocked"
done | sort | uniq -c
