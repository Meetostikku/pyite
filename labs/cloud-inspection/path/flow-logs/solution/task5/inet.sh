#!/bin/sh
# Task 5: a web request from the Internet, after cloudsync has had a few seconds to build the second flow log
sleep 8
curl -s -m 3 http://198.51.100.10/ >/dev/null
