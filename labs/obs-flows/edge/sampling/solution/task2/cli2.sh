# Task 2: the mix: 200 flows of 5 packets and 4 of 20,000, to isp2's host (about 45 seconds)
( sleep 2; flowgen --mix 198.51.100.1 > /tmp/flowgen-mix.txt 2>&1 ) &
