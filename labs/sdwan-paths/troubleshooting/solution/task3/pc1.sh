# a voice-like test stream to srv for a minute, in the background, so br1's counters can show where it goes
setsid sh -c 'iperf3 -c 10.0.0.10 -p 4100 -u -b 64k -l 160 -t 60 > /tmp/voice.log 2>&1' </dev/null >/dev/null 2>&1 &
sleep 2
true
