#!/bin/sh
# Task 2: traffic for the transit gateway's flow log, with appliance mode still off (after cloudsync has had a few
# seconds to build the flow log on hub); the records come at the end of the next 10-second window
sleep 8
for i in 1 2 3 4; do curl -s -m 2 -o /dev/null http://10.40.2.10/; done
sleep 15
