# a voice-like stream to srv (UDP port 4100 is in the voice class): 160-byte datagrams, 50 a second
iperf3 -c 10.0.0.10 -p 4100 -u -b 64k -l 160 -t 3 >/dev/null 2>&1
true
