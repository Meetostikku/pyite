#!/bin/bash
# Task 3: fw2 fails its health check and comes back. Stop the web server that answers the load balancer's TCP
# check on port 80, give the load balancer time for two failed checks (10 s apart), then start the server again
# the way the node starts it, and see fw2 come back: two successful checks, 10 s apart, put it back in service
# (healthy_threshold 2, interval 10 in gwlb.tf), so wait 30 s. Until then the load balancer sends every new flow to
# fw1. The load balancer's health log on gwlb records both changes.
pkill -f 'http[.]server 80' 2>/dev/null
sleep 40
pgrep -f 'http[.]server 80' >/dev/null || (cd /srv && python3 -m http.server 80 >/dev/null 2>&1 &)
sleep 30
