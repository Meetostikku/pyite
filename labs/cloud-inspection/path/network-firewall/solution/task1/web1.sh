#!/bin/sh
# Task 1: web1's traffic to app1, through the stateless rule group and the stateful engine
for i in 1 2 3 4; do curl -s -m 3 http://10.40.2.10/; done
ping -c 2 -W 1 10.40.2.10 || true
