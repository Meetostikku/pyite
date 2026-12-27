#!/usr/bin/env bash
# Task 4: requests through w1's NodePort, one a second in the background, for spine1's capture. Nodes are
# solved in name order (client, cp, spine1): the requests go on while cp's upgrade rolls out, and spine1
# captures once cp's agents all run in DSR mode. The loop stops by itself after 20 minutes.
setsid nohup sh -c 'for i in $(seq 1 1200); do curl -s -m 2 http://192.168.1.11:30080/ >/dev/null; sleep 1; done' \
  >/dev/null 2>&1 </dev/null &
